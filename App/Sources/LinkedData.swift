import DevDrawCore
import Foundation
import Observation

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
        let texts = await read(before)
        // The drawing may have changed in the meantime. Only what was read for a link that is still the same counts.
        let current = links.filter { link in before.contains { $0.alias == link.alias && $0.path == link.path } }.map(\.alias)
        take(DataReload(links, texts: texts.filter { current.contains($0.key) }), for: current)
        if !errors.isEmpty { model?.inspectorTab = .data }
    }

    private func read(_ links: [DataLink]) async -> [String: Result<String, DataFileError>] {
        isReading = true
        defer { isReading = false }
        return await access.read(links, for: model?.host?.drawingURL)
    }

    private func take(_ reload: DataReload, for aliases: [String]) {
        for alias in aliases { forget(alias) }
        errors.merge(reload.errors) { $1 }
        problems.merge(reload.problems) { $1 }
        sources.merge(reload.sources) { $1 }
        set(reload.links)
    }

    private func forget(_ alias: String) {
        errors = errors.filter { DataNames.alias(of: $0.key) != alias }
        problems[alias] = nil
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

    /// Links a file that the user picked, under a new alias or in place of another file.
    /// - Returns: why it was not linked, or nil.
    func link(_ url: URL, as alias: String) async -> String? {
        guard let drawing = model?.host?.drawingURL else { return DataFileError.unsavedDrawing.message }
        let isNew = link(alias) == nil
        if isNew, let problem = links.problem(withNewAlias: alias) { return problem }
        let known = access.items
        do { try access.add(url, isFolder: false) } catch { return error.localizedDescription }
        var link = link(alias) ?? DataLink(alias: alias, path: "")
        link.path = DataPath.relative(DataDisk.path(of: url), to: DataPath.folder(of: DataDisk.path(of: drawing)))
        let reload = await DataReload([link], texts: read([link]))
        if let error = reload.errors[alias] {
            if let added = access.items.last, !known.contains(where: { $0.path == added.path }) { access.remove(added) }
            return error
        }
        var all = links
        if let index = all.firstIndex(where: { $0.alias == alias }) { all[index] = reload.links[0] } else { all.append(reload.links[0]) }
        forget(alias)
        errors.merge(reload.errors) { $1 }
        problems.merge(reload.problems) { $1 }
        sources.merge(reload.sources) { $1 }
        set(all)
        return nil
    }

    func remove(_ alias: String) {
        forget(alias)
        set(links.filter { $0.alias != alias })
    }

    /// Gives access to a folder, and reads everything again.
    func allowFolder(_ url: URL) async -> String? {
        do { try access.add(url, isFolder: true) } catch { return error.localizedDescription }
        await reload()
        return nil
    }

    // MARK: Queries

    func save(_ query: DataQuery, alias: String, replacing old: String?, source: DataSource) {
        if let old { errors[alias + "." + old] = nil }
        errors[alias + "." + query.name] = nil
        set(links.setting(query, alias: alias, replacing: old, source: source))
    }

    func removeQuery(_ name: String, alias: String) {
        errors[alias + "." + name] = nil
        set(links.removingQuery(name, alias: alias))
    }
}

extension DocumentModel {
    /// Writes a variable into the open label, or at the end of the selected object's, or into a new text box.
    func insertVariable(_ key: String) {
        let text = "%\(key)%"
        if insertIntoLabel(text) { return }
        if selection.count == 1, let id = selection.first, var object = session.drawing.object(id) {
            let old = object.label.text
            object.label.text += (old.isEmpty || old.last?.isWhitespace == true ? "" : " ") + text
            perform([.update(object)])
        } else {
            paste(text)
        }
    }
}
