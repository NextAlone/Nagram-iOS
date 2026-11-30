// MARK: NAGRAM — Shared by grid rendering and sensitive-media evidence selection.
func directMediaProgressiveSize(width: Int, sizes: [Int32]) -> Int64 {
    if !sizes.isEmpty && width <= 64 {
        return Int64(sizes[0])
    } else if sizes.count > 2 && width <= 160 {
        return Int64(sizes[2])
    } else if sizes.count > 4 && width <= 400 {
        return Int64(sizes[4])
    } else {
        return Int64.max
    }
}
