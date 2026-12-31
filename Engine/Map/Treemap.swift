import CoreGraphics

/// Squarified treemap layout: splits a rectangle by size while keeping tiles close to square.
nonisolated enum Treemap {
    /// `values` must be sorted largest first. Returns one rectangle per value, in the same order.
    static func layout(_ values: [Double], in rect: CGRect) -> [CGRect] {
        let total = values.reduce(0, +)
        guard total > 0, rect.width > 1, rect.height > 1 else { return values.map { _ in .zero } }

        let areas = values.map { $0 * rect.width * rect.height / total }
        var tiles: [CGRect] = []
        var free = rect
        var row: [Double] = []

        /// The most stretched tile in a row laid along `side`. Lower is better, 1 is a perfect square.
        func worst(_ row: [Double], _ side: Double) -> Double {
            let sum = row.reduce(0, +)
            guard sum > 0, let largest = row.max(), let smallest = row.min() else { return .infinity }
            return max(side * side * largest / (sum * sum), sum * sum / (side * side * smallest))
        }

        func place(_ row: [Double]) {
            let sum = row.reduce(0, +)
            if free.width >= free.height {
                let width = sum / free.height
                var y = free.minY
                for area in row {
                    tiles.append(CGRect(x: free.minX, y: y, width: width, height: area / width))
                    y += area / width
                }
                free = CGRect(x: free.minX + width, y: free.minY, width: free.width - width, height: free.height)
            } else {
                let height = sum / free.width
                var x = free.minX
                for area in row {
                    tiles.append(CGRect(x: x, y: free.minY, width: area / height, height: height))
                    x += area / height
                }
                free = CGRect(x: free.minX, y: free.minY + height, width: free.width, height: free.height - height)
            }
        }

        for area in areas {
            let side = min(free.width, free.height)
            if row.isEmpty || worst(row + [area], side) <= worst(row, side) {
                row.append(area)
            } else {
                place(row)
                row = [area]
            }
        }
        if !row.isEmpty { place(row) }
        return tiles
    }
}
