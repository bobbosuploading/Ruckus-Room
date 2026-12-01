import Foundation

/// A square on the board's 15 × 15 grid (x right, y down).
public struct GridPoint: Hashable, Sendable {
    public var x: Int
    public var y: Int

    public init(_ x: Int, _ y: Int) {
        self.x = x
        self.y = y
    }
}

/// The cross-shaped race board: a 52-square loop around the arms of a cross, a corner yard
/// for each of the four sides, a 5-square home lane up the middle of each arm, and the home
/// in the center. Pure geometry and numbers, so the rules can be tested and the TV can draw it.
///
/// A piece's `progress` counts squares from its side's start square: 0...50 is the loop,
/// 51...55 its home lane, and `home` (56) means it made it home. A piece in its yard has none.
public enum PachisiBoard {
    public static let gridSize = 15
    public static let trackLength = 52
    /// Squares between one side's start and the next.
    public static let sideOffset = 13
    /// Last progress on the shared loop; after it a piece turns into its home lane.
    public static let lastLoopProgress = 50
    public static let laneLength = 5
    public static let home = lastLoopProgress + laneLength + 1

    /// The loop, clockwise, starting at side 0's start square.
    public static let track: [GridPoint] = {
        var cells: [GridPoint] = []
        func run(_ points: [(Int, Int)]) { cells += points.map { GridPoint($0.0, $0.1) } }
        run((1...5).map { ($0, 6) })            // left arm, top row, heading right
        run((0...5).reversed().map { (6, $0) })  // top arm, left column, heading up
        run([(7, 0)])
        run((0...5).map { (8, $0) })            // top arm, right column, heading down
        run((9...14).map { ($0, 6) })           // right arm, top row, heading right
        run([(14, 7)])
        run((9...14).reversed().map { ($0, 8) }) // right arm, bottom row, heading left
        run((9...14).map { (8, $0) })           // bottom arm, right column, heading down
        run([(7, 14)])
        run((9...14).reversed().map { (6, $0) }) // bottom arm, left column, heading up
        run((0...5).reversed().map { ($0, 8) })  // left arm, bottom row, heading left
        run([(0, 7), (0, 6)])
        return cells
    }()

    /// Each side's start square on the loop.
    public static func startIndex(side: Int) -> Int { (side * sideOffset) % trackLength }

    /// Start squares and the star squares eight steps after them. Nobody gets bumped here.
    public static let safeIndices: Set<Int> = Set((0..<4).flatMap { [startIndex(side: $0), startIndex(side: $0) + 8] })

    /// "?" squares: four and ten steps after each start square (never a safe square).
    public static let surpriseIndices: Set<Int> = Set((0..<4).flatMap { [startIndex(side: $0) + 4, startIndex(side: $0) + 10] })

    /// Which board sides are used for a number of teams, spread out for fairness.
    public static func sides(forTeams count: Int) -> [Int] {
        switch count {
        case ...1: [0]
        case 2: [0, 2]
        case 3: [0, 1, 2]
        default: [0, 1, 2, 3]
        }
    }

    /// Loop index for a piece on the shared loop, or nil in the home lane or home.
    public static func trackIndex(side: Int, progress: Int) -> Int? {
        guard (0...lastLoopProgress).contains(progress) else { return nil }
        return (startIndex(side: side) + progress) % trackLength
    }

    /// The grid square for a piece on the loop or in its home lane (nil at home).
    public static func cell(side: Int, progress: Int) -> GridPoint? {
        if let index = trackIndex(side: side, progress: progress) { return track[index] }
        let step = progress - lastLoopProgress
        guard (1...laneLength).contains(step) else { return nil }
        switch side % 4 {
        case 0: return GridPoint(step, 7)
        case 1: return GridPoint(7, step)
        case 2: return GridPoint(14 - step, 7)
        default: return GridPoint(7, 14 - step)
        }
    }

    /// Top-left corner of a side's 6 × 6 yard.
    public static func yardOrigin(side: Int) -> GridPoint {
        switch side % 4 {
        case 0: GridPoint(0, 0)
        case 1: GridPoint(9, 0)
        case 2: GridPoint(9, 9)
        default: GridPoint(0, 9)
        }
    }

    /// Where a piece waits in its yard, in grid units (the center of square (x, y) is x + 0.5).
    public static func yardSpot(side: Int, piece: Int) -> (x: Double, y: Double) {
        let origin = yardOrigin(side: side)
        let spots: [(Double, Double)] = [(2, 2), (4, 2), (2, 4), (4, 4)]
        let spot = spots[piece % spots.count]
        return (Double(origin.x) + spot.0, Double(origin.y) + spot.1)
    }

    /// Where a piece that made it home sits, in the side's triangle in the center.
    public static func homeSpot(side: Int, piece: Int) -> (x: Double, y: Double) {
        let spread = (Double(piece) - 1.5) * 0.42
        switch side % 4 {
        case 0: return (6.72, 7.5 + spread)
        case 1: return (7.5 - spread, 6.72)
        case 2: return (8.28, 7.5 - spread)
        default: return (7.5 + spread, 8.28)
        }
    }

    /// Where to draw a piece, in grid units. Pieces sharing a square are fanned out by the TV.
    public static func position(side: Int, piece: Int, progress: Int?) -> (x: Double, y: Double) {
        guard let progress else { return yardSpot(side: side, piece: piece) }
        if progress >= home { return homeSpot(side: side, piece: piece) }
        guard let cell = cell(side: side, progress: progress) else { return homeSpot(side: side, piece: piece) }
        return (Double(cell.x) + 0.5, Double(cell.y) + 0.5)
    }
}
