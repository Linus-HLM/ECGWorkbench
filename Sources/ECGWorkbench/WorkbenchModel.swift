import ECGCore
import Foundation
import SwiftUI

struct OpenRecord: Sendable {
    let name: String
    let data: Data
    let key: String
    let tracing: Tracing?
    let importNote: String?

    init(url: URL) throws {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        name = url.deletingPathExtension().lastPathComponent
        data = try Data(contentsOf: url)
        key = ReviewArchive.key(for: data)
        do {
            tracing = try WatchPDF.read(data)
            importNote = nil
        } catch {
            tracing = nil
            importNote = error.localizedDescription
        }
    }
}

enum WorkbenchPage: String, CaseIterable, Identifiable {
    case report = "分析总览"
    case waveform = "波形复核"
    case beats = "逐搏数据"
    case variability = "心率变异性"
    case findings = "波形提示"
    case ai = "AI 解读"
    case profile = "个人资料"
    case references = "判读依据"
    var id: Self { self }
    var icon: String {
        switch self {
        case .report: "square.grid.2x2"
        case .waveform: "waveform.path.ecg"
        case .beats: "tablecells"
        case .variability: "chart.xyaxis.line"
        case .findings: "scope"
        case .references: "books.vertical"
        case .profile: "person.crop.circle"
        case .ai: "sparkles"
        }
    }
}

enum ReviewTool: Equatable {
    case browse, addBeat, landmark(Landmark)

    var instruction: String {
        switch self {
        case .browse: "点击总览定位心搏，拖动端点可校正。"
        case .addBeat: "在细节波形上点击实际的 R 点。"
        case .landmark(let marker): "在细节波形上点击\(marker.label)。"
        }
    }
}

enum SaveState: Equatable {
    case ready, saved, failed
}

enum AIPhase: Equatable {
    case idle, checking, generating, cancelled, failed(String)
    var busy: Bool { self == .checking || self == .generating }
}

@MainActor
final class WorkbenchModel: ObservableObject {
    @Published private(set) var record: OpenRecord?
    @Published private(set) var session: ReviewSession?
    @Published private(set) var analysis: ReviewAnalysis?
    @Published private(set) var detailAnchor = 0.0
    @Published private(set) var isLoading = false
    @Published private(set) var saveState = SaveState.ready
    @Published private(set) var note: String?
    @Published var page = WorkbenchPage.report
    @Published var editing = false
    @Published var tool = ReviewTool.browse
    @Published var zoom = 1.05
    @Published var showingPDF = false
    @Published var openError: String?

    @Published private(set) var profile = PersonalProfile()
    @Published var profileDraft = PersonalProfile()
    @Published private(set) var profileError: String?
    @Published private(set) var profileReadFailed = false
    @Published private(set) var aiDraft = ""
    @Published private(set) var aiPhase: AIPhase = .idle
    @Published private(set) var aiReview: SavedAIReview?
    @Published private(set) var aiArchiveNote: String?
    @Published private(set) var connection = "尚未检查本机连接"
    @Published private(set) var checkingConnection = false
    @Published var recordingQuestion = "" {
        didSet { if oldValue != recordingQuestion { invalidateAI() } }
    }

    private let profileStore: PersonalProfileStore
    private let aiStore: AIReviewStore
    private let ollama = OllamaReview()
    private var generation: Task<Void, Never>?
    private var generationID: UUID?
    private var storedReview: SavedAIReview?
    private let archive: ReviewArchive
    private var openTask: Task<Void, Never>?
    private var canSave = true

    init(archive: ReviewArchive? = nil, supportDirectory: URL? = nil) {
        let appSupport = supportDirectory ?? URL.applicationSupportDirectory
            .appendingPathComponent("ECGWorkbench", isDirectory: true)
        self.archive = archive ?? ReviewArchive(directory: appSupport.appendingPathComponent("Reviews"))
        profileStore = PersonalProfileStore(directory: appSupport.appendingPathComponent("Personal", isDirectory: true))
        aiStore = AIReviewStore(directory: appSupport.appendingPathComponent("Interpretations", isDirectory: true))
        do { let saved = try profileStore.load(); profile = saved; profileDraft = saved }
        catch { profileReadFailed = true; profileError = "已有个人资料无法读取，原文件已保留。" }
    }

    var tracing: Tracing? { record?.tracing }
    var beats: [Beat] { session?.beats.sorted { $0.anchor < $1.anchor } ?? [] }
    var selectedBeat: Beat? { session?.beats.first { $0.id == session?.selectedBeat } }
    var selectedResult: BeatResult? { analysis?.results.first { $0.id == session?.selectedBeat } }

    var detailRange: ClosedRange<Double> {
        guard let tracing else { return 0...1 }
        let width = min(zoom, tracing.duration)
        let left = max(0, min(detailAnchor - width * 0.48, tracing.duration - width))
        return left...(left + width)
    }

    func open(_ url: URL) {
        openTask?.cancel()
        invalidateAI()
        isLoading = true
        openTask = Task { [archive] in
            do {
                let imported = try await Task.detached(priority: .userInitiated) {
                    let record = try OpenRecord(url: url)
                    let restored = Result { try archive.load(for: record.key) }
                    let candidates = record.tracing.map(BeatCandidates.propose) ?? []
                    return (record, restored, candidates)
                }.value
                guard !Task.isCancelled else { return }
                let (record, restored, candidates) = imported
                var session: ReviewSession?
                canSave = true
                saveState = .ready
                switch restored {
                case .success(let saved):
                    session = saved
                    if saved != nil { saveState = .saved }
                case .failure:
                    canSave = false
                    saveState = .failed
                }
                if let tracing = record.tracing {
                    session = ReviewSession(automatic: candidates, restoring: session)
                    let active = session?.beats.filter { !$0.discarded } ?? []
                    let representative = active.max { a, b in
                        let aPoints = a.automatic?.points.count ?? 0
                        let bPoints = b.automatic?.points.count ?? 0
                        if aPoints != bPoints { return aPoints < bPoints }
                        return abs(a.anchor - tracing.duration / 2) > abs(b.anchor - tracing.duration / 2)
                    }
                    if session?.selectedBeat == nil { session?.selectedBeat = representative?.id }
                }
                let defaultSelection = session?.beats.first?.id
                if session?.selectedBeat.flatMap({ id in session?.beats.first { $0.id == id } }) == nil {
                    session?.selectedBeat = defaultSelection
                }

                self.record = record
                self.session = session
                page = .report
                editing = false
                tool = .browse
                note = canSave ? nil : "已有复核记录无法读取。本次修改不会覆盖原记录。"
                showingPDF = false
                detailAnchor = selectedBeat?.anchor ?? 1
                recalculate()
                aiArchiveNote = nil
                do { storedReview = try aiStore.load(for: record.key) }
                catch { storedReview = nil; aiArchiveNote = "已有 AI 解读无法读取，可重新生成。" }
                recordingQuestion = storedReview?.question ?? ""
                restoreAIIfMatching()
                isLoading = false
            } catch {
                guard !Task.isCancelled else { return }
                openError = error.localizedDescription
                isLoading = false
            }
        }
    }

    func select(_ beat: Beat) {
        session?.selectedBeat = beat.id
        detailAnchor = beat.anchor
        tool = .browse
        note = nil
    }

    func inspect(_ beat: Beat) {
        select(beat)
        page = .waveform
    }

    func beatNumber(_ beat: Beat) -> Int {
        (beats.firstIndex { $0.id == beat.id } ?? 0) + 1
    }

    func setEditing(_ enabled: Bool) {
        editing = enabled
        tool = .browse
        note = nil
    }

    func focus(_ time: Double) {
        guard let tracing else { return }
        detailAnchor = min(max(time, 0), tracing.duration)
        if tool != .addBeat { tool = .browse }
        note = nil
    }

    func step(_ offset: Int) {
        let available = beats.filter { !$0.discarded }
        guard !available.isEmpty else { return }
        let current = available.firstIndex { $0.id == selectedBeat?.id }
        let index = max(0, min((current ?? (offset > 0 ? -1 : available.count)) + offset, available.count - 1))
        select(available[index])
    }

    func choose(_ next: ReviewTool) {
        tool = tool == next ? .browse : next
        note = nil
    }

    func clickWaveform(at time: Double) {
        switch tool {
        case .browse:
            if let closest = beats.filter({ !$0.discarded }).min(by: {
                abs($0.anchor - time) < abs($1.anchor - time)
            }), abs(closest.anchor - time) < 0.14 {
                select(closest)
            }
        case .addBeat:
            guard let sample = tracing?.sample(at: time) else {
                note = "这里没有可标记的波形。"
                return
            }
            guard !beats.contains(where: { !$0.discarded && abs($0.anchor - sample.time) < 0.12 }) else {
                note = "附近已有心搏，可选中后调整 R 点。"
                return
            }
            let beat = Beat(candidate: nil, manualTime: sample.time)
            session?.beats.append(beat)
            select(beat)
            commit()
        case .landmark(let landmark):
            if place(landmark, at: time) {
                tool = .browse
                commit()
            }
        }
    }

    @discardableResult
    func place(_ landmark: Landmark, at time: Double) -> Bool {
        guard let session, let id = session.selectedBeat,
              let index = session.beats.firstIndex(where: { $0.id == id }),
              let sample = tracing?.sample(at: time) else {
            note = "这里没有可标记的波形。"
            return false
        }
        var beat = session.beats[index]
        guard !beat.discarded else { return false }
        let sorted = beats.filter { !$0.discarded }
        guard let sortedIndex = sorted.firstIndex(where: { $0.id == id }) else { return false }
        let lower = sortedIndex == 0 ? beat.anchor - 1 : sorted[sortedIndex - 1].anchor
        let upper = sortedIndex == sorted.count - 1 ? beat.anchor + 1 : sorted[sortedIndex + 1].anchor
        let point = sample.time
        guard point > lower, point < upper,
              landmark != .rPeak || abs(point - (beat.candidate ?? beat.anchor)) < 0.25,
              beat.set(landmark, at: point) else {
            note = "请检查端点时序，并将端点放在选中的心搏内。"
            return false
        }
        self.session?.beats[index] = beat
        note = nil
        recalculate()
        return true
    }

    func clear(_ landmark: Landmark) {
        changeSelected {
            if landmark != .rPeak || $0.candidate != nil { $0.landmarks[landmark] = nil }
            if landmark == .rPeak { $0.verifiedR = false }
        }
    }

    func setMissing(_ reason: MissingReason?, for metric: Metric) {
        changeSelected { $0.missing[metric] = reason }
    }

    func toggleDiscarded() {
        changeSelected { $0.discarded.toggle() }
        tool = .browse
    }

    func updateFormula(_ formula: QTFormula) {
        session?.formula = formula
        commit()
    }

    func commit() {
        recalculate()
        guard canSave, let session, let record else { return }
        do {
            try archive.save(session, for: record.key)
            saveState = .saved
        } catch {
            saveState = .failed
        }
    }

    private func changeSelected(_ change: (inout Beat) -> Void) {
        guard var session, let id = session.selectedBeat,
              let index = session.beats.firstIndex(where: { $0.id == id }) else { return }
        change(&session.beats[index])
        self.session = session
        note = nil
        commit()
    }

    private func recalculate() {
        invalidateAI()
        if let tracing, let session {
            analysis = ReviewAnalysis(tracing: tracing, session: session)
        } else {
            analysis = nil
        }
    }
    var hasProfileChanges: Bool { profileDraft != profile }

    func saveProfile() {
        guard !profileReadFailed, profileDraft.validationError == nil, hasProfileChanges else { return }
        do {
            var next = profileDraft
            next.updatedAt = Date()
            try profileStore.save(next)
            profile = next
            profileDraft = next
            profileError = nil
            invalidateAI()
        } catch { profileError = "个人资料保存失败，请检查本机磁盘空间与目录权限后重试。" }
    }

    func checkConnection() {
        guard !checkingConnection else { return }
        checkingConnection = true
        Task {
            defer { checkingConnection = false }
            do { let info = try await ollama.checkModel(); connection = info.vision ? "本地模型就绪 · 支持图文" : "本地模型就绪 · 仅文本" }
            catch { connection = error.localizedDescription }
        }
    }

    private func evidence() -> ReviewEvidence? {
        guard let tracing, let record, let session, let analysis else { return nil }
        return ReviewEvidence(tracing: tracing, session: session, analysis: analysis, profile: profile,
                              recordKey: record.key, question: recordingQuestion)
    }

    func restoreAIIfMatching() {
        guard !aiPhase.busy, let storedReview, let evidence = evidence(), storedReview.fingerprint == evidence.fingerprint else { return }
        aiReview = storedReview
    }

    func generateAI() {
        guard !isLoading, !aiPhase.busy, !hasProfileChanges, recordingQuestion.count <= 800,
              let record, let tracing, let evidence = evidence() else { return }
        let id = UUID()
        let question = recordingQuestion
        generationID = id
        aiDraft = ""
        aiPhase = .checking
        aiArchiveNote = nil
        generation = Task {
            defer { if generationID == id { generation = nil; generationID = nil } }
            do {
                let info = try await ollama.checkModel()
                try Task.checkCancellation()
                guard generationID == id else { return }
                connection = info.vision ? "本地模型就绪 · 支持图文" : "本地模型就绪 · 仅文本"
                aiPhase = .generating
                let image = info.vision ? await Task.detached(priority: .userInitiated) { WaveformImage.png(tracing) }.value : nil
                if info.vision && image == nil { throw OllamaProblem.image }
                try Task.checkCancellation()
                let result = try await ollama.interpret(evidence, image: image) { text in
                    await self.updateDraft(text, for: id)
                }
                try Task.checkCancellation()
                guard generationID == id, self.record?.key == record.key else { return }
                let review = SavedAIReview(evidence: evidence, question: question, info: info, includedImage: image != nil, result: result)
                aiReview = review
                storedReview = review
                aiDraft = ""
                aiPhase = .idle
                do { try aiStore.save(review, for: record.key) }
                catch { aiArchiveNote = "解读已生成，本次未能写入磁盘。" }
            } catch {
                guard generationID == id, !Task.isCancelled else { return }
                aiDraft = ""
                aiPhase = .failed(error.localizedDescription)
            }
        }
    }

    func cancelAI() {
        invalidateAI()
        aiPhase = .cancelled
        restoreAIIfMatching()
    }

    private func updateDraft(_ text: String, for id: UUID) {
        guard generationID == id else { return }
        aiDraft = text
    }

    private func invalidateAI() {
        aiDraft = ""
        generationID = nil
        generation?.cancel()
        generation = nil
        aiPhase = .idle
        aiReview = nil
    }

}
