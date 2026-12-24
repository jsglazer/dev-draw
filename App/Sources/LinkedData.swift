import DevDrawCore
import Foundation
import Observation

#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

/// The linked data files of an open drawing: reading them again, and what went wrong.
///
/// The values themselves are part of the drawing, so undo covers them. What is here lasts only while the drawing is open.
@MainActor
@Observable
final class LinkedData {
    let access: DataAccess
    /// Why values are out of date, by alias for a whole file or by `alias.name` for one query.
    private(set) var errors: [String: String] = [:]
    /// What a file holds that labels cannot use, by alias.
    private(set) var problems: [String: [String]] = [:]
    /// The files as they were last read, by alias.
    private(set) var sources: [String: DataSource] = [:]
    /// The files that DevDraw may not read, by alias. Choosing one of them again helps.
    private(set) var needsAccess: Set<String> = []
    private(set) var isReading = false
    @ObservationIgnored weak var model: DocumentModel?

    init(access: DataAccess) { self.access = access }

    var links: [DataLink] { model?.session.drawing.data ?? [] }

    func link(_ alias: String) -> DataLink? { links.first { $0.alias == alias } }
    func isOutdated(_ key: String) -> Bool { errors[DataNames.alias(of: key)] != nil || errors[key] != nil }

    // MARK: Reading

    /// Reads all linked files again. What cannot be read keeps its values and gets an error.
    func reload() async {
        let before = links
        guard !isReading, !before.isEmpty else { return }
        await take(read(before), for: before)
        if !errors.isEmpty { model?.inspectorTab = .data }
    }

    /// Uses what was read, in one undo step.
    private func take(_ texts: [String: Result<String, DataFileError>], for before: [DataLink]) {
        // The drawing may have changed in the meantime. Only what was read for a link that is still the same counts.
        let current = links.filter { link in before.contains { $0.alias == link.alias && $0.path == link.path } }.map(\.alias)
        take(DataReload(links, texts: texts.filter { current.contains($0.key) }), texts, for: current)
    }

    private func read(_ links: [DataLink]) async -> [String: Result<String, DataFileError>] {
        isReading = true
        defer { isReading = false }
        return await access.read(links, for: model?.host?.drawingURL)
    }

    private func take(_ reload: DataReload, _ texts: [String: Result<String, DataFileError>], for aliases: [String]) {
        for alias in aliases {
            forget(alias)
            if case let .failure(error)? = texts[alias], error.isAboutAccess { needsAccess.insert(alias) }
        }
        errors.merge(reload.errors) { $1 }
        problems.merge(reload.problems) { $1 }
        sources.merge(reload.sources) { $1 }
        set(reload.links)
    }

    private func forget(_ alias: String) {
        errors = errors.filter { DataNames.alias(of: $0.key) != alias }
        problems[alias] = nil
        needsAccess.remove(alias)
        sources[alias] = nil
    }

    private func set(_ links: [DataLink]) { model?.perform([.setData(links)]) }

    /// The content of a linked file, for writing a query. Reads the file if that has not happened yet.
    func source(for alias: String) async -> Result<DataSource, DataFileError> {
        if let known = sources[alias] { return .success(known) }
        guard let link = link(alias) else { return .failure(.notFound) }
        switch await read([link])[alias] ?? .failure(.unreadable) {
        case let .failure(error): return .failure(error)
        case let .success(text):
            guard let source = try? DataSource(fileName: link.path, text: text) else { return .failure(.unreadable) }
            sources[alias] = source
            return .success(source)
        }
    }

    // MARK: Files

    /// The path of a linked file on this device.
    func path(of link: DataLink) -> String? {
        model?.host?.drawingURL.map { DataPath.resolve(link.path, in: DataPath.folder(of: DataDisk.path(of: $0))) }
    }

    /// What opens a linked file in DevData, the app for editing data files. It holds only where the file is.
    func devDataURL(for link: DataLink) -> URL? {
        guard let path = path(of: link) else { return nil }
        var parts = URLComponents()
        (parts.scheme, parts.host, parts.queryItems) = ("devdata", "open", [URLQueryItem(name: "file", value: path)])
        // Some programs read a plus sign as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacing("+", with: "%2B")
        return parts.url
    }

    /// - Returns: why it could not be opened, or nil.
    func openInDevData(_ link: DataLink) async -> String? {
        guard let url = devDataURL(for: link) else { return DataFileError.unsavedDrawing.message }
        #if os(macOS)
            let isOpen = NSWorkspace.shared.urlForApplication(toOpen: url) != nil && NSWorkspace.shared.open(url)
        #else
            let isOpen = UIApplication.shared.canOpenURL(url) ? await UIApplication.shared.open(url) : false
        #endif
        guard isOpen else { return "DevData is not installed on this device, so “\(DataPath.fileName(of: link.path))” cannot be opened in it." }
        model?.note("Edit \(link.alias) in DevData")
        return nil
    }

    /// The link that a file has already.
    /// - Parameter alias: a link that does not count, because the file is picked for it.
    func existingLink(to url: URL, except alias: String? = nil) -> DataLink? {
        let isOpen = url.startAccessingSecurityScopedResource()
        defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
        let picked = DataDisk.path(of: url)
        return links.first { link in link.alias != alias && path(of: link).map { DataPath.isSame($0, picked) } == true }
    }

    /// Takes a file that the user picked because DevDraw had no access to it. The link keeps its name and queries.
    /// - Returns: why that did not work, or nil.
    func giveAccess(to url: URL, for alias: String) async -> String? {
        guard let link = link(alias) else { return nil }
        // A file that was moved may be picked in its new place, but another one is a mistake.
        let name = DataPath.fileName(of: link.path)
        guard url.lastPathComponent.compare(name, options: .caseInsensitive) == .orderedSame else {
            return "“\(url.lastPathComponent)” is not the file of \(alias), which is “\(name)”. "
                + "To use it instead, pick Choose Another File… in the menu of \(alias)."
        }
        return await self.link(url, as: alias)
    }

    /// Links a file that the user picked, under a new alias or in place of another file. Links with a warning are read again as well, since the
    /// reason for it may be gone.
    /// - Returns: why it was not linked, or nil.
    func link(_ url: URL, as alias: String) async -> String? {
        guard let drawing = model?.host?.drawingURL else { return DataFileError.unsavedDrawing.message }
        let isNew = link(alias) == nil
        if isNew, let problem = links.problem(withNewAlias: alias) { return problem }
        let known = access.items
        do { try access.add(url, isFolder: false) } catch { return error.localizedDescription }
        var link = link(alias) ?? DataLink(alias: alias, path: "")
        link.path = DataPath.relative(DataDisk.path(of: url), to: DataPath.folder(of: DataDisk.path(of: drawing)))
        let others = links.filter { $0.alias != alias && hasWarning($0.alias) }
        let texts = await read([link] + others)
        let reload = DataReload([link], texts: texts)
        if let error = reload.errors[alias] {
            if let added = access.items.last, !known.contains(where: { $0.path == added.path }) { access.remove(added) }
            return error
        }
        var all = links
        if let index = all.firstIndex(where: { $0.alias == alias }) { all[index] = reload.links[0] } else { all.append(reload.links[0]) }
        // Together with the others, so that it is one undo step.
        let same = all.filter { link in link.alias == alias || others.contains { $0.alias == link.alias && $0.path == link.path } }.map(\.alias)
        take(DataReload(all, texts: texts.filter { same.contains($0.key) }), texts, for: same)
        model?.note("\(isNew ? "Link" : "Read") \(url.lastPathComponent) as \(alias)")
        return nil
    }

    /// Whether the file or one of its queries has a warning.
    private func hasWarning(_ alias: String) -> Bool { errors.keys.contains { DataNames.alias(of: $0) == alias } }

    func remove(_ alias: String) {
        forget(alias)
        set(links.filter { $0.alias != alias })
        model?.note("Remove Link: \(alias)")
    }

    /// Gives access to a folder, and reads everything again.
    func allowFolder(_ url: URL) async -> String? {
        do { try access.add(url, isFolder: true) } catch { return error.localizedDescription }
        model?.note("Allow Folder “\(url.lastPathComponent)”")
        await reload()
        return nil
    }

    // MARK: Queries

    func save(_ query: DataQuery, alias: String, replacing old: String?, source: DataSource) {
        if let old { errors[alias + "." + old] = nil }
        errors[alias + "." + query.name] = nil
        set(links.setting(query, alias: alias, replacing: old, source: source))
        model?.note("\(old == nil ? "New" : "Edit") Query: \(alias).\(query.name)")
    }

    func removeQuery(_ name: String, alias: String) {
        errors[alias + "." + name] = nil
        set(links.removingQuery(name, alias: alias))
        model?.note("Remove Query: \(alias).\(name)")
    }
}

extension DocumentModel {
    /// Writes a variable into the open label, or at the end of the selected object's, or into a new text box.
    func insertVariable(_ key: String) {
        let text = "%\(key)%"
        if insertIntoLabel(text) { return note("Insert \(key)") }
        if selection.count == 1, let id = selection.first, var object = session.drawing.object(id) {
            let old = object.label.text
            object.label.text += (old.isEmpty || old.last?.isWhitespace == true ? "" : " ") + text
            guard perform([.update(object)]) else { return }
            note("Insert \(key)", on: [id])
        } else {
            paste(text)
            note(described("Insert \(key)", on: selection))
            remember("Insert", on: selection)
        }
    }
}
