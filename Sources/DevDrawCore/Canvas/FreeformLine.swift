import CoreGraphics

/// Turns the trail of a pointer into a path with few points.
enum FreeformLine {
    static func shape(id: String, through points: [DrawingPoint], isClosed: Bool) -> DrawingShape {
        let box = CGRect(around: points)
        // A level or upright line still needs a frame with some size.
        let width = max(box.width, 1), height = max(box.height, 1)
        var shape = DrawingShape(id: id, kind: .path, x: box.minX, y: box.minY, width: width, height: height)
        shape.points = points.map { DrawingPoint(x: ($0.x - box.minX) / width, y: ($0.y - box.minY) / height) }
        shape.isClosed = isClosed
        shape.isSmooth = true
        return shape
    }

    /// Leaves out points that are closer than `tolerance` to the line through the others (Ramer, Douglas and Peucker).
    static func simplified(_ points: [DrawingPoint], tolerance: Double) -> [DrawingPoint] {
        guard points.count > 2 else { return points }
        var keep = [Bool](repeating: false, count: points.count)
        keep[0] = true
        keep[points.count - 1] = true
        // A list of ranges instead of recursion, so that a very long trail cannot exhaust the stack.
        var ranges = [(0, points.count - 1)]
        while let (first, last) = ranges.popLast() {
            var farthest = (index: first, distance: tolerance)
            for index in first + 1 ..< max(last, first + 1) {
                let distance = points[index].distance(toLineFrom: points[first], to: points[last])
                if distance > farthest.distance { farthest = (index, distance) }
            }
            guard farthest.index != first else { continue }
            keep[farthest.index] = true
            ranges += [(first, farthest.index), (farthest.index, last)]
        }
        return zip(points, keep).filter(\.1).map(\.0)
    }

    /// At most as many points as a path may have.
    static func limited(_ points: [DrawingPoint]) -> [DrawingPoint] {
        points.count > DrawingLimits.maxPoints ? thinned(points, to: DrawingLimits.maxPoints) : points
    }

    static func thinned(_ points: [DrawingPoint], to count: Int) -> [DrawingPoint] {
        (0 ..< count).map { points[$0 * (points.count - 1) / (count - 1)] }
    }
}
