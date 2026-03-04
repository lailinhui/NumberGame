//
//  GameScene.swift
//  Number
//
//  Created by laisx on 2026/3/4.
//

import AppKit
import SpriteKit

enum GameMode: String, Codable {
    case mode2048 = "2048"
    case three = "Three"

    mutating func cycle() {
        self = (self == .mode2048) ? .three : .mode2048
    }

    var displayNameCN: String {
        switch self {
        case .mode2048:
            return "2048 模式"
        case .three:
            return "1+2 模式"
        }
    }

    var conceptTextCN: String {
        switch self {
        case .mode2048:
            return "同数字相邻可合并"
        case .three:
            return "1+2=3，3+3=6"
        }
    }

    var startCandidates: [Int] {
        switch self {
        case .mode2048:
            return [2, 4, 8]
        case .three:
            return [1, 2, 3]
        }
    }

    func spawnCandidates(upTo maxTile: Int) -> [Int] {
        switch self {
        case .mode2048:
            var values: [Int] = []
            var value = 2
            while value <= maxTile {
                values.append(value)
                value *= 2
            }
            return values.isEmpty ? [2] : values
        case .three:
            var values: [Int] = []
            if maxTile >= 1 { values.append(1) }
            if maxTile >= 2 { values.append(2) }
            var value = 3
            while value <= maxTile {
                values.append(value)
                value *= 2
            }
            return values.isEmpty ? [1] : values
        }
    }
}

enum BoardDimension: Int, CaseIterable, Codable {
    case four = 4
    case five = 5
    case six = 6

    mutating func cycle() {
        let all = Self.allCases
        guard let index = all.firstIndex(of: self) else { return }
        self = all[(index + 1) % all.count]
    }

    var displayNameCN: String {
        "\(rawValue)x\(rawValue)"
    }
}

enum MoveMode: String, Codable {
    case step = "Step"
    case slide = "Slide"

    mutating func cycle() {
        self = (self == .step) ? .slide : .step
    }

    var displayNameCN: String {
        switch self {
        case .step:
            return "逐步移动"
        case .slide:
            return "移动到底"
        }
    }
}

enum MoveDirection: CaseIterable {
    case left
    case right
    case up
    case down
}

struct GameConfig {
    var mode: GameMode
    var dimension: BoardDimension
    var moveMode: MoveMode
}

struct MoveResult {
    let changed: Bool
    let mergeGain: Int
    let becameGameOver: Bool
}

private struct UndoSnapshot {
    let board: [[Int]]
    let mergeScore: Int
    let nextTile: Int
    let isGameOver: Bool
}

struct HistoryRecord: Codable {
    let score: Int
    let boardSize: Int
    let mode: GameMode
    let moveMode: MoveMode
    let finalBoard: [[Int]]
    let date: Date
}

final class HistoryStore {
    private let key = "number_history_records_v1"

    func loadTopRecords() -> [HistoryRecord] {
        guard
            let data = UserDefaults.standard.data(forKey: key),
            let records = try? JSONDecoder().decode([HistoryRecord].self, from: data)
        else {
            return []
        }

        return records
            .sorted { lhs, rhs in
                if lhs.score == rhs.score {
                    return lhs.date > rhs.date
                }
                return lhs.score > rhs.score
            }
            .prefix(3)
            .map { $0 }
    }

    func addRecord(_ record: HistoryRecord) {
        var records = loadAllRecords()
        records.append(record)
        records.sort { lhs, rhs in
            if lhs.score == rhs.score {
                return lhs.date > rhs.date
            }
            return lhs.score > rhs.score
        }

        // 只持久化前 50 条，避免无限增长。
        if records.count > 50 {
            records = Array(records.prefix(50))
        }

        if let data = try? JSONEncoder().encode(records) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private func loadAllRecords() -> [HistoryRecord] {
        guard
            let data = UserDefaults.standard.data(forKey: key),
            let records = try? JSONDecoder().decode([HistoryRecord].self, from: data)
        else {
            return []
        }
        return records
    }
}

final class GameEngine {
    var mode: GameMode
    var dimension: BoardDimension
    var moveMode: MoveMode

    private(set) var board: [[Int]] = []
    private(set) var mergeScore: Int = 0
    private(set) var nextTile: Int = 0
    private(set) var isGameOver: Bool = false

    private var undoSnapshot: UndoSnapshot?
    private let spawnAlpha = 1.15

    init(config: GameConfig) {
        self.mode = config.mode
        self.dimension = config.dimension
        self.moveMode = config.moveMode
        startNewGame()
    }

    var boardSize: Int { dimension.rawValue }

    var maxTile: Int {
        board.flatMap { $0 }.max() ?? 0
    }

    var minTile: Int? {
        board.flatMap { $0 }.filter { $0 > 0 }.min()
    }

    var emptyCount: Int {
        board.flatMap { $0 }.filter { $0 == 0 }.count
    }

    var totalScore: Int {
        let maxBonus = Int(round(2.5 * pow(Double(maxTile), 1.35)))
        return mergeScore + maxBonus + emptyCount * 5
    }

    var canUndo: Bool {
        undoSnapshot != nil
    }

    func apply(config: GameConfig) {
        mode = config.mode
        dimension = config.dimension
        moveMode = config.moveMode
    }

    func startNewGame() {
        let size = boardSize
        board = Array(repeating: Array(repeating: 0, count: size), count: size)

        let maxCount = max(2, Int(floor(Double(size * size) * 0.6)))
        let initCount = Int.random(in: 2...maxCount)

        var positions: [(Int, Int)] = []
        positions.reserveCapacity(size * size)
        for row in 0..<size {
            for col in 0..<size {
                positions.append((row, col))
            }
        }
        positions.shuffle()

        let candidates = mode.startCandidates
        for index in 0..<initCount {
            let pos = positions[index]
            board[pos.0][pos.1] = candidates.randomElement() ?? candidates[0]
        }

        mergeScore = 0
        undoSnapshot = nil
        isGameOver = false
        nextTile = drawNextTile()

        if !hasAnyValidMoves() {
            isGameOver = true
        }
    }

    func undo() -> Bool {
        guard let snapshot = undoSnapshot else { return false }
        board = snapshot.board
        mergeScore = snapshot.mergeScore
        nextTile = snapshot.nextTile
        isGameOver = snapshot.isGameOver
        undoSnapshot = nil
        return true
    }

    func move(_ direction: MoveDirection) -> MoveResult {
        guard !isGameOver else {
            return MoveResult(changed: false, mergeGain: 0, becameGameOver: false)
        }

        let movement = executeMove(on: board, direction: direction)
        guard movement.changed else {
            return MoveResult(changed: false, mergeGain: 0, becameGameOver: false)
        }

        undoSnapshot = UndoSnapshot(board: board, mergeScore: mergeScore, nextTile: nextTile, isGameOver: isGameOver)

        board = movement.board
        mergeScore += movement.mergeGain

        _ = spawnNextTile(for: direction)
        nextTile = drawNextTile()

        let previousGameOver = isGameOver
        isGameOver = !hasAnyValidMoves()

        return MoveResult(
            changed: true,
            mergeGain: movement.mergeGain,
            becameGameOver: !previousGameOver && isGameOver
        )
    }

    private func hasAnyValidMoves() -> Bool {
        for direction in MoveDirection.allCases {
            if executeMove(on: board, direction: direction).changed {
                return true
            }
        }
        return false
    }

    private func executeMove(on source: [[Int]], direction: MoveDirection) -> (board: [[Int]], mergeGain: Int, changed: Bool) {
        var working = source
        var changed = false
        var mergeGain = 0

        for index in 0..<boardSize {
            let line = readLine(from: working, index: index, direction: direction)
            let processed = processLine(line)
            if processed.changed {
                changed = true
                mergeGain += processed.mergeGain
            }
            writeLine(&working, index: index, direction: direction, line: processed.line)
        }

        return (working, mergeGain, changed)
    }

    private func processLine(_ input: [Int]) -> (line: [Int], mergeGain: Int, changed: Bool) {
        switch moveMode {
        case .slide:
            return processLineSlide(input)
        case .step:
            return processLineStep(input)
        }
    }

    private func processLineSlide(_ input: [Int]) -> (line: [Int], mergeGain: Int, changed: Bool) {
        let compact = input.filter { $0 > 0 }
        var output: [Int] = []
        output.reserveCapacity(input.count)

        var gain = 0
        var index = 0
        while index < compact.count {
            if index + 1 < compact.count, canMerge(compact[index], compact[index + 1]) {
                let merged = mergedValue(compact[index], compact[index + 1])
                output.append(merged)
                gain += merged
                index += 2
            } else {
                output.append(compact[index])
                index += 1
            }
        }

        while output.count < input.count {
            output.append(0)
        }

        return (output, gain, output != input)
    }

    private func processLineStep(_ input: [Int]) -> (line: [Int], mergeGain: Int, changed: Bool) {
        guard input.count >= 2 else {
            return (input, 0, false)
        }

        var output = input
        var gain = 0
        var changed = false
        var mergedTargets: Set<Int> = []

        for idx in 1..<output.count {
            let value = output[idx]
            if value == 0 {
                continue
            }

            let target = idx - 1
            let targetValue = output[target]

            if targetValue == 0 {
                output[target] = value
                output[idx] = 0
                changed = true
                continue
            }

            if canMerge(targetValue, value), !mergedTargets.contains(target) {
                let merged = mergedValue(targetValue, value)
                output[target] = merged
                output[idx] = 0
                mergedTargets.insert(target)
                gain += merged
                changed = true
            }
        }

        return (output, gain, changed)
    }

    private func canMerge(_ lhs: Int, _ rhs: Int) -> Bool {
        guard lhs > 0, rhs > 0 else { return false }

        switch mode {
        case .mode2048:
            return lhs == rhs
        case .three:
            if (lhs == 1 && rhs == 2) || (lhs == 2 && rhs == 1) {
                return true
            }
            return lhs >= 3 && lhs == rhs && lhs % 3 == 0
        }
    }

    private func mergedValue(_ lhs: Int, _ rhs: Int) -> Int {
        switch mode {
        case .mode2048:
            return lhs + rhs
        case .three:
            if (lhs == 1 && rhs == 2) || (lhs == 2 && rhs == 1) {
                return 3
            }
            return lhs + rhs
        }
    }

    private func readLine(from board: [[Int]], index: Int, direction: MoveDirection) -> [Int] {
        switch direction {
        case .left:
            return board[index]
        case .right:
            return Array(board[index].reversed())
        case .up:
            return (0..<boardSize).map { board[$0][index] }
        case .down:
            return (0..<boardSize).map { board[boardSize - 1 - $0][index] }
        }
    }

    private func writeLine(_ board: inout [[Int]], index: Int, direction: MoveDirection, line: [Int]) {
        switch direction {
        case .left:
            board[index] = line
        case .right:
            board[index] = Array(line.reversed())
        case .up:
            for row in 0..<boardSize {
                board[row][index] = line[row]
            }
        case .down:
            for row in 0..<boardSize {
                board[boardSize - 1 - row][index] = line[row]
            }
        }
    }

    private func spawnNextTile(for direction: MoveDirection) -> Bool {
        let empties = emptyPositions()
        guard !empties.isEmpty else { return false }

        let preferred = directionalPositions(direction: direction, empties: empties)
        let candidatePositions = preferred.isEmpty ? empties : preferred

        guard let pos = candidatePositions.randomElement() else { return false }
        board[pos.0][pos.1] = nextTile
        return true
    }

    private func emptyPositions() -> [(Int, Int)] {
        var result: [(Int, Int)] = []
        for row in 0..<boardSize {
            for col in 0..<boardSize where board[row][col] == 0 {
                result.append((row, col))
            }
        }
        return result
    }

    private func directionalPositions(direction: MoveDirection, empties: [(Int, Int)]) -> [(Int, Int)] {
        let maxIndex = boardSize - 1

        func distance(row: Int, col: Int) -> Int {
            switch direction {
            case .left:
                return maxIndex - col
            case .right:
                return col
            case .up:
                return maxIndex - row
            case .down:
                return row
            }
        }

        let minDistance = empties.map { distance(row: $0.0, col: $0.1) }.min() ?? 0
        return empties.filter { distance(row: $0.0, col: $0.1) == minDistance }
    }

    private func drawNextTile() -> Int {
        let maxCandidate = max(maxTile, mode.startCandidates[0])
        let candidates = mode.spawnCandidates(upTo: maxCandidate)
        if candidates.count == 1 {
            return candidates[0]
        }

        let weighted = candidates.map { value in
            (value, pow(Double(value), -spawnAlpha))
        }

        let total = weighted.reduce(0.0) { $0 + $1.1 }
        var sample = Double.random(in: 0..<total)

        for (value, weight) in weighted {
            sample -= weight
            if sample <= 0 {
                return value
            }
        }

        return weighted.last?.0 ?? candidates[0]
    }
}

final class SoundEffectPlayer {
    var enabled = true

    func playStart() {
        play(named: "Glass")
    }

    func playMove() {
        play(named: "Pop")
    }

    func playMerge() {
        play(named: "Submarine")
    }

    func playGameOver() {
        play(named: "Basso")
    }

    private func play(named soundName: String) {
        guard enabled else { return }
        if let sound = NSSound(named: NSSound.Name(soundName)) {
            sound.play()
        } else {
            NSSound.beep()
        }
    }
}

final class GameScene: SKScene {
    private enum ScenePhase {
        case start
        case playing
        case history
    }

    private var selectedConfig = GameConfig(mode: .mode2048, dimension: .four, moveMode: .slide)
    private var engine = GameEngine(config: GameConfig(mode: .mode2048, dimension: .four, moveMode: .slide))

    private let historyStore = HistoryStore()
    private let soundPlayer = SoundEffectPlayer()

    private var phase: ScenePhase = .start
    private var didSaveCurrentRound = false

    // 游戏页节点
    private let gameRoot = SKNode()
    private let hudNode = SKNode()
    private let boardNode = SKNode()
    private let controlsNode = SKNode()

    private let scoreLabel = SKLabelNode(fontNamed: "PingFangSC-Semibold")
    private let infoLabel = SKLabelNode(fontNamed: "PingFangSC-Regular")
    private let statusLabel = SKLabelNode(fontNamed: "PingFangSC-Regular")
    private let helpLabel = SKLabelNode(fontNamed: "PingFangSC-Regular")
    private let nextTitleLabel = SKLabelNode(fontNamed: "PingFangSC-Semibold")
    private let nextPreviewNode = SKNode()

    private var gameButtons: [String: SKShapeNode] = [:]
    private var gameButtonTitles: [String: SKLabelNode] = [:]
    private var gameOverOverlay: SKNode?

    // 开始页节点
    private let startNode = SKNode()
    private let startTitleLabel = SKLabelNode(fontNamed: "PingFangSC-Semibold")
    private let startSubLabel = SKLabelNode(fontNamed: "PingFangSC-Regular")
    private let modeConceptLabel = SKLabelNode(fontNamed: "PingFangSC-Regular")
    private var menuButtons: [String: SKShapeNode] = [:]
    private var menuButtonTitles: [String: SKLabelNode] = [:]

    // 历史页节点
    private let historyNode = SKNode()
    private var historyButtons: [String: SKShapeNode] = [:]

    private var boardSideLength: CGFloat = 420

    override func didMove(to view: SKView) {
        anchorPoint = CGPoint(x: 0.5, y: 0.5)
        backgroundColor = SKColor(calibratedRed: 0.09, green: 0.10, blue: 0.12, alpha: 1)

        addChild(gameRoot)
        addChild(startNode)
        addChild(historyNode)

        configureGamePage()
        configureStartPage()
        enterStartPage()
    }

    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        switch phase {
        case .start:
            layoutStartPage()
        case .playing:
            layoutGamePage()
            redrawBoard(animated: false)
            drawNextPreview()
            updateGameHud(lastMoveInvalid: false)
        case .history:
            renderHistoryPage()
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = event.location(in: self)

        switch phase {
        case .start:
            if let key = tappedButtonKey(at: point, prefix: "mbtn_") {
                handleMenuButton(key)
            }
        case .playing:
            if let key = tappedButtonKey(at: point, prefix: "gbtn_") {
                handleGameButton(key)
            }
        case .history:
            if let key = tappedButtonKey(at: point, prefix: "hbtn_") {
                handleHistoryButton(key)
            }
        }
    }

    override func keyDown(with event: NSEvent) {
        switch phase {
        case .start:
            handleStartKey(event)
        case .playing:
            handleGameKey(event)
        case .history:
            handleHistoryKey(event)
        }
    }

    // MARK: - 页面切换

    private func enterStartPage() {
        phase = .start
        gameRoot.isHidden = true
        historyNode.isHidden = true
        startNode.isHidden = false
        removeGameOverOverlay()
        layoutStartPage()
        refreshMenuTexts()
    }

    private func enterGamePage() {
        phase = .playing
        startNode.isHidden = true
        historyNode.isHidden = true
        gameRoot.isHidden = false

        removeGameOverOverlay()
        engine.apply(config: selectedConfig)
        engine.startNewGame()
        didSaveCurrentRound = false

        layoutGamePage()
        redrawBoard(animated: false)
        drawNextPreview()
        updateGameHud(lastMoveInvalid: false)
        soundPlayer.playStart()
    }

    private func enterHistoryPage() {
        phase = .history
        startNode.isHidden = true
        gameRoot.isHidden = true
        historyNode.isHidden = false
        renderHistoryPage()
    }

    // MARK: - 开始页

    private func configureStartPage() {
        startNode.addChild(startTitleLabel)
        startNode.addChild(startSubLabel)
        startNode.addChild(modeConceptLabel)

        startTitleLabel.text = "数字合并"
        startTitleLabel.fontSize = 46
        startTitleLabel.fontColor = SKColor(calibratedRed: 0.98, green: 0.88, blue: 0.40, alpha: 1)
        startTitleLabel.verticalAlignmentMode = .center

        startSubLabel.text = "开始游戏前请先选择配置"
        startSubLabel.fontSize = 16
        startSubLabel.fontColor = SKColor(calibratedWhite: 0.80, alpha: 1)
        startSubLabel.verticalAlignmentMode = .center

        modeConceptLabel.fontSize = 14
        modeConceptLabel.fontColor = SKColor(calibratedWhite: 0.72, alpha: 1)
        modeConceptLabel.verticalAlignmentMode = .center

        createMenuButton(key: "mode", title: "模式")
        createMenuButton(key: "size", title: "棋盘")
        createMenuButton(key: "move", title: "移动")
        createMenuButton(key: "sound", title: "音效")
        createMenuButton(key: "start", title: "开始游戏", width: 200)
        createMenuButton(key: "history", title: "查看历史", width: 200)
    }

    private func layoutStartPage() {
        let top = size.height / 2

        startTitleLabel.position = CGPoint(x: 0, y: top - 110)
        startSubLabel.position = CGPoint(x: 0, y: top - 150)
        modeConceptLabel.position = CGPoint(x: 0, y: top - 320)

        let firstY = top - 220
        let rowGap: CGFloat = 52

        menuButtons["mode"]?.position = CGPoint(x: -160, y: firstY)
        menuButtons["size"]?.position = CGPoint(x: 160, y: firstY)
        menuButtons["move"]?.position = CGPoint(x: -160, y: firstY - rowGap)
        menuButtons["sound"]?.position = CGPoint(x: 160, y: firstY - rowGap)
        menuButtons["start"]?.position = CGPoint(x: -110, y: firstY - rowGap * 2.3)
        menuButtons["history"]?.position = CGPoint(x: 110, y: firstY - rowGap * 2.3)
    }

    private func refreshMenuTexts() {
        menuButtonTitles["mode"]?.text = "模式：\(selectedConfig.mode.displayNameCN)"
        menuButtonTitles["size"]?.text = "棋盘：\(selectedConfig.dimension.displayNameCN)"
        menuButtonTitles["move"]?.text = "移动：\(selectedConfig.moveMode.displayNameCN)"
        menuButtonTitles["sound"]?.text = soundPlayer.enabled ? "音效：开启" : "音效：关闭"
        modeConceptLabel.text = "当前规则：\(selectedConfig.mode.conceptTextCN)"
    }

    private func handleMenuButton(_ key: String) {
        switch key {
        case "mode":
            selectedConfig.mode.cycle()
            refreshMenuTexts()
        case "size":
            selectedConfig.dimension.cycle()
            refreshMenuTexts()
        case "move":
            selectedConfig.moveMode.cycle()
            refreshMenuTexts()
        case "sound":
            soundPlayer.enabled.toggle()
            refreshMenuTexts()
        case "start":
            enterGamePage()
        case "history":
            enterHistoryPage()
        default:
            break
        }
    }

    private func handleStartKey(_ event: NSEvent) {
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""

        switch event.keyCode {
        case 36:
            enterGamePage()
        default:
            switch key {
            case "m":
                selectedConfig.mode.cycle()
                refreshMenuTexts()
            case "b":
                selectedConfig.dimension.cycle()
                refreshMenuTexts()
            case "v":
                selectedConfig.moveMode.cycle()
                refreshMenuTexts()
            case "o":
                soundPlayer.enabled.toggle()
                refreshMenuTexts()
            case "h":
                enterHistoryPage()
            default:
                break
            }
        }
    }

    // MARK: - 游戏页

    private func configureGamePage() {
        gameRoot.addChild(hudNode)
        gameRoot.addChild(boardNode)
        gameRoot.addChild(controlsNode)

        scoreLabel.fontSize = 24
        scoreLabel.fontColor = SKColor(calibratedWhite: 0.95, alpha: 1)
        scoreLabel.horizontalAlignmentMode = .left
        scoreLabel.verticalAlignmentMode = .center
        hudNode.addChild(scoreLabel)

        infoLabel.fontSize = 15
        infoLabel.fontColor = SKColor(calibratedWhite: 0.80, alpha: 1)
        infoLabel.horizontalAlignmentMode = .left
        infoLabel.verticalAlignmentMode = .center
        hudNode.addChild(infoLabel)

        statusLabel.fontSize = 14
        statusLabel.fontColor = SKColor(calibratedWhite: 0.86, alpha: 1)
        statusLabel.horizontalAlignmentMode = .left
        statusLabel.verticalAlignmentMode = .center
        hudNode.addChild(statusLabel)

        helpLabel.fontSize = 12
        helpLabel.fontColor = SKColor(calibratedWhite: 0.63, alpha: 1)
        helpLabel.horizontalAlignmentMode = .left
        helpLabel.verticalAlignmentMode = .center
        helpLabel.text = "方向键/WASD 移动，Z 回退，N 重新开始，Esc 返回开始页"
        hudNode.addChild(helpLabel)

        nextTitleLabel.text = "下一个"
        nextTitleLabel.fontSize = 16
        nextTitleLabel.fontColor = SKColor(calibratedWhite: 0.92, alpha: 1)
        nextTitleLabel.horizontalAlignmentMode = .center
        nextTitleLabel.verticalAlignmentMode = .center
        hudNode.addChild(nextTitleLabel)
        hudNode.addChild(nextPreviewNode)

        createGameButton(key: "left", title: "左")
        createGameButton(key: "up", title: "上")
        createGameButton(key: "down", title: "下")
        createGameButton(key: "right", title: "右")
        createGameButton(key: "new", title: "重开")
        createGameButton(key: "undo", title: "回退")
        createGameButton(key: "home", title: "首页")
        createGameButton(key: "sound", title: "音效")
    }

    private func layoutGamePage() {
        let top = size.height / 2
        let left = -size.width / 2
        let bottom = -size.height / 2

        scoreLabel.position = CGPoint(x: left + 24, y: top - 34)
        infoLabel.position = CGPoint(x: left + 24, y: top - 64)
        statusLabel.position = CGPoint(x: left + 24, y: top - 92)
        helpLabel.position = CGPoint(x: left + 24, y: bottom + 18)

        nextTitleLabel.position = CGPoint(x: size.width / 2 - 78, y: top - 34)
        nextPreviewNode.position = CGPoint(x: size.width / 2 - 78, y: top - 82)

        boardSideLength = min(size.width * 0.76, size.height * 0.63)
        boardNode.position = CGPoint(x: 0, y: -6)

        let row1 = bottom + 96
        let row2 = bottom + 54
        let stepX: CGFloat = 96
        let startX = left + 80

        gameButtons["left"]?.position = CGPoint(x: startX, y: row2)
        gameButtons["up"]?.position = CGPoint(x: startX + stepX, y: row1)
        gameButtons["down"]?.position = CGPoint(x: startX + stepX, y: row2)
        gameButtons["right"]?.position = CGPoint(x: startX + stepX * 2, y: row2)

        gameButtons["new"]?.position = CGPoint(x: startX + stepX * 3.4, y: row1)
        gameButtons["undo"]?.position = CGPoint(x: startX + stepX * 3.4, y: row2)
        gameButtons["home"]?.position = CGPoint(x: startX + stepX * 4.6, y: row1)
        gameButtons["sound"]?.position = CGPoint(x: startX + stepX * 4.6, y: row2)
    }

    private func redrawBoard(animated: Bool) {
        boardNode.removeAllChildren()

        let size = engine.boardSize
        let spacing = max(6.0, boardSideLength * 0.016)
        let tileSize = (boardSideLength - spacing * CGFloat(size + 1)) / CGFloat(size)

        let boardBackground = SKShapeNode(
            rectOf: CGSize(width: boardSideLength, height: boardSideLength),
            cornerRadius: max(10, boardSideLength * 0.03)
        )
        boardBackground.fillColor = SKColor(calibratedWhite: 0.18, alpha: 1)
        boardBackground.strokeColor = SKColor(calibratedWhite: 0.30, alpha: 1)
        boardBackground.lineWidth = 2
        boardNode.addChild(boardBackground)

        let maxTile = engine.maxTile
        let minTile = engine.minTile

        for row in 0..<size {
            for col in 0..<size {
                let center = tileCenter(row: row, col: col, tileSize: tileSize, spacing: spacing)
                let value = engine.board[row][col]

                let slot = SKShapeNode(rectOf: CGSize(width: tileSize, height: tileSize), cornerRadius: max(8, tileSize * 0.12))
                slot.fillColor = SKColor(calibratedWhite: 0.24, alpha: 1)
                slot.strokeColor = SKColor(calibratedWhite: 0.31, alpha: 1)
                slot.lineWidth = 1
                slot.position = center
                boardNode.addChild(slot)

                guard value > 0 else { continue }

                let tile = makeTileNode(value: value, side: tileSize)
                tile.position = center

                if value == maxTile {
                    tile.strokeColor = SKColor(calibratedRed: 1.0, green: 0.86, blue: 0.18, alpha: 1)
                    tile.lineWidth = 4
                    tile.glowWidth = 2.5
                } else if value == minTile {
                    tile.strokeColor = SKColor(calibratedRed: 0.82, green: 0.90, blue: 1.0, alpha: 1)
                    tile.lineWidth = 2.5
                } else {
                    tile.strokeColor = SKColor(calibratedWhite: 0.18, alpha: 1)
                    tile.lineWidth = 1.6
                }

                boardNode.addChild(tile)

                if animated {
                    tile.alpha = 0
                    tile.setScale(0.92)
                    tile.run(SKAction.group([
                        SKAction.fadeIn(withDuration: 0.08),
                        SKAction.scale(to: 1.0, duration: 0.10)
                    ]))
                }
            }
        }
    }

    private func drawNextPreview() {
        nextPreviewNode.removeAllChildren()

        let slotSide: CGFloat = 54
        let slot = SKShapeNode(rectOf: CGSize(width: slotSide, height: slotSide), cornerRadius: 9)
        slot.fillColor = SKColor(calibratedWhite: 0.24, alpha: 1)
        slot.strokeColor = SKColor(calibratedWhite: 0.34, alpha: 1)
        slot.lineWidth = 1.5
        nextPreviewNode.addChild(slot)

        let tile = makeTileNode(value: engine.nextTile, side: slotSide)
        tile.strokeColor = SKColor(calibratedRed: 0.98, green: 0.88, blue: 0.40, alpha: 1)
        tile.lineWidth = 2.2
        nextPreviewNode.addChild(tile)
    }

    private func updateGameHud(lastMoveInvalid: Bool) {
        let minText = engine.minTile.map(String.init) ?? "-"

        scoreLabel.text = "分数：\(engine.totalScore)（合并分：\(engine.mergeScore)）"
        infoLabel.text = "模式：\(engine.mode.displayNameCN)  棋盘：\(engine.boardSize)x\(engine.boardSize)  移动：\(engine.moveMode.displayNameCN)  最小：\(minText)  最大：\(engine.maxTile)"

        if engine.isGameOver {
            statusLabel.text = "没有可移动方向，游戏结束。"
        } else if lastMoveInvalid {
            statusLabel.text = "该方向无法移动，请尝试其他方向。"
        } else {
            statusLabel.text = "提示：最大数字越大，最终加成越高。"
        }

        gameButtonTitles["sound"]?.text = soundPlayer.enabled ? "音效：开" : "音效：关"
        setGameButtonEnabled("undo", enabled: engine.canUndo && !engine.isGameOver)
    }

    private func handleGameButton(_ key: String) {
        switch key {
        case "left":
            handleMove(.left)
        case "right":
            handleMove(.right)
        case "up":
            handleMove(.up)
        case "down":
            handleMove(.down)
        case "new", "retry":
            restartCurrentGame()
        case "undo":
            _ = performUndo()
        case "home", "toStart":
            enterStartPage()
        case "sound":
            soundPlayer.enabled.toggle()
            updateGameHud(lastMoveInvalid: false)
        default:
            break
        }
    }

    private func handleMove(_ direction: MoveDirection) {
        let result = engine.move(direction)
        guard result.changed else {
            updateGameHud(lastMoveInvalid: true)
            return
        }

        if result.mergeGain > 0 {
            soundPlayer.playMerge()
        } else {
            soundPlayer.playMove()
        }

        redrawBoard(animated: true)
        drawNextPreview()
        updateGameHud(lastMoveInvalid: false)

        if result.becameGameOver {
            saveHistoryIfNeeded()
            soundPlayer.playGameOver()
            showGameOverOverlay()
        }
    }

    private func restartCurrentGame() {
        removeGameOverOverlay()
        engine.startNewGame()
        didSaveCurrentRound = false
        soundPlayer.playStart()
        redrawBoard(animated: false)
        drawNextPreview()
        updateGameHud(lastMoveInvalid: false)
    }

    @discardableResult
    private func performUndo() -> Bool {
        guard engine.undo() else { return false }
        removeGameOverOverlay()
        redrawBoard(animated: false)
        drawNextPreview()
        updateGameHud(lastMoveInvalid: false)
        return true
    }

    private func handleGameKey(_ event: NSEvent) {
        switch event.keyCode {
        case 123:
            handleMove(.left)
        case 124:
            handleMove(.right)
        case 125:
            handleMove(.down)
        case 126:
            handleMove(.up)
        case 53:
            enterStartPage()
        default:
            let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
            switch key {
            case "a": handleMove(.left)
            case "d": handleMove(.right)
            case "s": handleMove(.down)
            case "w": handleMove(.up)
            case "z": _ = performUndo()
            case "n": restartCurrentGame()
            case "o":
                soundPlayer.enabled.toggle()
                updateGameHud(lastMoveInvalid: false)
            case "q":
                enterStartPage()
            default:
                break
            }
        }
    }

    private func showGameOverOverlay() {
        removeGameOverOverlay()

        let overlay = SKNode()
        overlay.zPosition = 120

        let panelWidth = min(boardSideLength * 0.9, size.width * 0.8)
        let panelHeight = min(200, size.height * 0.33)

        let panel = SKShapeNode(rectOf: CGSize(width: panelWidth, height: panelHeight), cornerRadius: 16)
        panel.fillColor = SKColor(calibratedWhite: 0.08, alpha: 0.94)
        panel.strokeColor = SKColor(calibratedWhite: 0.32, alpha: 1)
        panel.lineWidth = 2
        overlay.addChild(panel)

        let title = SKLabelNode(fontNamed: "PingFangSC-Semibold")
        title.text = "游戏结束"
        title.fontSize = 26
        title.fontColor = SKColor(calibratedRed: 1.0, green: 0.86, blue: 0.18, alpha: 1)
        title.position = CGPoint(x: 0, y: 48)
        title.verticalAlignmentMode = .center
        panel.addChild(title)

        let detail = SKLabelNode(fontNamed: "PingFangSC-Regular")
        detail.text = "最终分数：\(engine.totalScore)   最大数字：\(engine.maxTile)"
        detail.fontSize = 16
        detail.fontColor = SKColor(calibratedWhite: 0.94, alpha: 1)
        detail.position = CGPoint(x: 0, y: 12)
        detail.verticalAlignmentMode = .center
        panel.addChild(detail)

        let retryBtn = makeButton(prefix: "gbtn_", key: "retry", title: "同配置再来一局", size: CGSize(width: 160, height: 36), fontSize: 13)
        retryBtn.shape.position = CGPoint(x: -96, y: -58)
        panel.addChild(retryBtn.shape)

        let homeBtn = makeButton(prefix: "gbtn_", key: "toStart", title: "返回开始页", size: CGSize(width: 140, height: 36), fontSize: 13)
        homeBtn.shape.position = CGPoint(x: 92, y: -58)
        panel.addChild(homeBtn.shape)

        overlay.alpha = 0
        overlay.run(SKAction.fadeIn(withDuration: 0.18))
        gameRoot.addChild(overlay)
        gameOverOverlay = overlay
    }

    private func removeGameOverOverlay() {
        gameOverOverlay?.removeFromParent()
        gameOverOverlay = nil
    }

    private func saveHistoryIfNeeded() {
        guard !didSaveCurrentRound else { return }
        didSaveCurrentRound = true

        let record = HistoryRecord(
            score: engine.totalScore,
            boardSize: engine.boardSize,
            mode: engine.mode,
            moveMode: engine.moveMode,
            finalBoard: engine.board,
            date: Date()
        )
        historyStore.addRecord(record)
    }

    // MARK: - 历史页

    private func renderHistoryPage() {
        historyNode.removeAllChildren()
        historyButtons.removeAll()

        let top = size.height / 2

        let title = SKLabelNode(fontNamed: "PingFangSC-Semibold")
        title.text = "历史最高 3 局"
        title.fontSize = 34
        title.fontColor = SKColor(calibratedRed: 0.98, green: 0.88, blue: 0.40, alpha: 1)
        title.position = CGPoint(x: 0, y: top - 60)
        title.verticalAlignmentMode = .center
        historyNode.addChild(title)

        let back = makeButton(prefix: "hbtn_", key: "back", title: "返回", size: CGSize(width: 140, height: 36), fontSize: 13)
        back.shape.position = CGPoint(x: size.width / 2 - 96, y: top - 56)
        historyNode.addChild(back.shape)
        historyButtons["back"] = back.shape

        let records = historyStore.loadTopRecords()
        if records.isEmpty {
            let emptyLabel = SKLabelNode(fontNamed: "PingFangSC-Regular")
            emptyLabel.text = "暂无历史对局，先开始一局吧。"
            emptyLabel.fontSize = 18
            emptyLabel.fontColor = SKColor(calibratedWhite: 0.82, alpha: 1)
            emptyLabel.position = CGPoint(x: 0, y: 0)
            emptyLabel.verticalAlignmentMode = .center
            historyNode.addChild(emptyLabel)
            return
        }

        let cardWidth = min(size.width * 0.86, 820)
        let cardHeight: CGFloat = min(148, max(124, size.height * 0.20))
        let startY = top - 136
        let gap: CGFloat = 14

        for (index, record) in records.enumerated() {
            let card = SKShapeNode(rectOf: CGSize(width: cardWidth, height: cardHeight), cornerRadius: 14)
            card.fillColor = SKColor(calibratedWhite: 0.16, alpha: 1)
            card.strokeColor = SKColor(calibratedWhite: 0.30, alpha: 1)
            card.lineWidth = 1.8
            card.position = CGPoint(x: 0, y: startY - CGFloat(index) * (cardHeight + gap) - cardHeight / 2)
            historyNode.addChild(card)

            let rankLabel = SKLabelNode(fontNamed: "PingFangSC-Semibold")
            rankLabel.text = "第 \(index + 1) 名  ·  分数 \(record.score)"
            rankLabel.fontSize = 18
            rankLabel.fontColor = SKColor(calibratedWhite: 0.94, alpha: 1)
            rankLabel.horizontalAlignmentMode = .left
            rankLabel.verticalAlignmentMode = .center
            rankLabel.position = CGPoint(x: -cardWidth / 2 + 16, y: cardHeight / 2 - 26)
            card.addChild(rankLabel)

            let metaLabel = SKLabelNode(fontNamed: "PingFangSC-Regular")
            metaLabel.text = "模式：\(record.mode.displayNameCN)  棋盘：\(record.boardSize)x\(record.boardSize)  移动：\(record.moveMode.displayNameCN)"
            metaLabel.fontSize = 13
            metaLabel.fontColor = SKColor(calibratedWhite: 0.78, alpha: 1)
            metaLabel.horizontalAlignmentMode = .left
            metaLabel.verticalAlignmentMode = .center
            metaLabel.position = CGPoint(x: -cardWidth / 2 + 16, y: cardHeight / 2 - 52)
            card.addChild(metaLabel)

            let conceptLabel = SKLabelNode(fontNamed: "PingFangSC-Regular")
            conceptLabel.text = "规则概念：\(record.mode.conceptTextCN)"
            conceptLabel.fontSize = 13
            conceptLabel.fontColor = SKColor(calibratedWhite: 0.70, alpha: 1)
            conceptLabel.horizontalAlignmentMode = .left
            conceptLabel.verticalAlignmentMode = .center
            conceptLabel.position = CGPoint(x: -cardWidth / 2 + 16, y: cardHeight / 2 - 74)
            card.addChild(conceptLabel)

            let boardTitle = SKLabelNode(fontNamed: "PingFangSC-Regular")
            boardTitle.text = "失败时棋盘"
            boardTitle.fontSize = 12
            boardTitle.fontColor = SKColor(calibratedWhite: 0.74, alpha: 1)
            boardTitle.position = CGPoint(x: cardWidth / 2 - 78, y: cardHeight / 2 - 18)
            boardTitle.verticalAlignmentMode = .center
            card.addChild(boardTitle)

            let miniBoard = makeMiniBoard(board: record.finalBoard, side: min(88, cardHeight - 40))
            miniBoard.position = CGPoint(x: cardWidth / 2 - 80, y: -10)
            card.addChild(miniBoard)
        }
    }

    private func handleHistoryButton(_ key: String) {
        if key == "back" {
            enterStartPage()
        }
    }

    private func handleHistoryKey(_ event: NSEvent) {
        if event.keyCode == 53 || event.charactersIgnoringModifiers?.lowercased() == "h" {
            enterStartPage()
        }
    }

    // MARK: - 视觉工具

    private func makeMiniBoard(board: [[Int]], side: CGFloat) -> SKNode {
        let container = SKNode()
        let size = max(1, board.count)
        let gap: CGFloat = 2.2
        let tileSide = (side - gap * CGFloat(size + 1)) / CGFloat(size)

        let bg = SKShapeNode(rectOf: CGSize(width: side, height: side), cornerRadius: 5)
        bg.fillColor = SKColor(calibratedWhite: 0.22, alpha: 1)
        bg.strokeColor = SKColor(calibratedWhite: 0.32, alpha: 1)
        bg.lineWidth = 1
        container.addChild(bg)

        for row in 0..<size {
            for col in 0..<size {
                let x = -side / 2 + gap + tileSide / 2 + CGFloat(col) * (tileSide + gap)
                let y = side / 2 - gap - tileSide / 2 - CGFloat(row) * (tileSide + gap)
                let value = board[row][col]

                let slot = SKShapeNode(rectOf: CGSize(width: tileSide, height: tileSide), cornerRadius: 2)
                slot.position = CGPoint(x: x, y: y)
                slot.fillColor = SKColor(calibratedWhite: 0.26, alpha: 1)
                slot.strokeColor = SKColor(calibratedWhite: 0.30, alpha: 1)
                slot.lineWidth = 0.8
                container.addChild(slot)

                if value > 0 {
                    let tile = SKShapeNode(rectOf: CGSize(width: tileSide, height: tileSide), cornerRadius: 2)
                    tile.position = CGPoint(x: x, y: y)
                    tile.fillColor = colorForTile(value)
                    tile.strokeColor = SKColor(calibratedWhite: 0.16, alpha: 1)
                    tile.lineWidth = 0.6

                    let label = SKLabelNode(fontNamed: "Menlo-Bold")
                    label.text = "\(value)"
                    label.fontSize = tileSide * 0.28
                    label.fontColor = textColorForTile(value)
                    label.verticalAlignmentMode = .center
                    label.horizontalAlignmentMode = .center
                    tile.addChild(label)
                    container.addChild(tile)
                }
            }
        }

        return container
    }

    private func makeTileNode(value: Int, side: CGFloat) -> SKShapeNode {
        let tile = SKShapeNode(rectOf: CGSize(width: side, height: side), cornerRadius: max(8, side * 0.12))
        tile.fillColor = colorForTile(value)

        let label = SKLabelNode(fontNamed: "Menlo-Bold")
        label.text = "\(value)"
        label.fontSize = fontSize(for: value, tileSize: side)
        label.fontColor = textColorForTile(value)
        label.verticalAlignmentMode = .center
        label.horizontalAlignmentMode = .center
        tile.addChild(label)

        return tile
    }

    private func tileCenter(row: Int, col: Int, tileSize: CGFloat, spacing: CGFloat) -> CGPoint {
        let top = boardSideLength / 2 - spacing - tileSize / 2
        let left = -boardSideLength / 2 + spacing + tileSize / 2
        let x = left + CGFloat(col) * (tileSize + spacing)
        let y = top - CGFloat(row) * (tileSize + spacing)
        return CGPoint(x: x, y: y)
    }

    private func fontSize(for value: Int, tileSize: CGFloat) -> CGFloat {
        let digits = String(value).count
        if digits <= 2 { return tileSize * 0.32 }
        if digits <= 3 { return tileSize * 0.27 }
        if digits <= 4 { return tileSize * 0.22 }
        return tileSize * 0.18
    }

    private func colorForTile(_ value: Int) -> SKColor {
        let level = max(1.0, log2(Double(value + 1)))
        let normalized = min(1.0, level / 12.0)
        let hue = CGFloat(0.12 + normalized * 0.28)
        let saturation = CGFloat(0.32 + normalized * 0.42)
        let brightness = CGFloat(0.93 - normalized * 0.35)
        return SKColor(calibratedHue: hue, saturation: saturation, brightness: brightness, alpha: 1)
    }

    private func textColorForTile(_ value: Int) -> SKColor {
        value >= 64 ? SKColor(calibratedWhite: 0.95, alpha: 1) : SKColor(calibratedWhite: 0.14, alpha: 1)
    }

    // MARK: - 按钮工具

    private func createGameButton(key: String, title: String) {
        let button = makeButton(prefix: "gbtn_", key: key, title: title, size: CGSize(width: 88, height: 34), fontSize: 13)
        controlsNode.addChild(button.shape)
        gameButtons[key] = button.shape
        gameButtonTitles[key] = button.label
    }

    private func createMenuButton(key: String, title: String, width: CGFloat = 240) {
        let button = makeButton(prefix: "mbtn_", key: key, title: title, size: CGSize(width: width, height: 40), fontSize: 14)
        startNode.addChild(button.shape)
        menuButtons[key] = button.shape
        menuButtonTitles[key] = button.label
    }

    private func makeButton(prefix: String, key: String, title: String, size: CGSize, fontSize: CGFloat) -> (shape: SKShapeNode, label: SKLabelNode) {
        let button = SKShapeNode(rectOf: size, cornerRadius: 9)
        button.name = "\(prefix)\(key)"
        button.lineWidth = 1.5
        button.fillColor = SKColor(calibratedWhite: 0.16, alpha: 1)
        button.strokeColor = SKColor(calibratedWhite: 0.40, alpha: 1)

        let label = SKLabelNode(fontNamed: "PingFangSC-Regular")
        label.name = "\(prefix)\(key)"
        label.fontSize = fontSize
        label.fontColor = SKColor(calibratedWhite: 0.95, alpha: 1)
        label.verticalAlignmentMode = .center
        label.horizontalAlignmentMode = .center
        label.text = title
        button.addChild(label)

        return (button, label)
    }

    private func tappedButtonKey(at point: CGPoint, prefix: String) -> String? {
        var node: SKNode? = atPoint(point)
        while let current = node {
            if let name = current.name, name.hasPrefix(prefix) {
                return String(name.dropFirst(prefix.count))
            }
            node = current.parent
        }
        return nil
    }

    private func setGameButtonEnabled(_ key: String, enabled: Bool) {
        guard let button = gameButtons[key], let label = gameButtonTitles[key] else { return }
        button.fillColor = enabled ? SKColor(calibratedWhite: 0.16, alpha: 1) : SKColor(calibratedWhite: 0.12, alpha: 1)
        button.strokeColor = enabled ? SKColor(calibratedWhite: 0.40, alpha: 1) : SKColor(calibratedWhite: 0.24, alpha: 1)
        label.fontColor = enabled ? SKColor(calibratedWhite: 0.95, alpha: 1) : SKColor(calibratedWhite: 0.50, alpha: 1)
    }
}
