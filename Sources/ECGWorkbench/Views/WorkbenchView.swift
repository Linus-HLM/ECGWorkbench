import ECGCore
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct WorkbenchView: View {
    @ObservedObject var model: WorkbenchModel
    @ViewState private var pickingFile = false
    @ViewState private var isDropTarget = false
    private let sidebarWidth: CGFloat = 176

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: sidebarWidth)
            GeometryReader { geo in
                if model.page == .profile || model.page == .ai {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 19) {
                            pageHeader(model.page == .ai ? model.tracing : nil)
                            if model.page == .profile { ProfilePage(model: model) }
                            else { AIReviewPage(model: model, openPDF: { pickingFile = true }) }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 25).padding(.top, 18).padding(.bottom, 24)
                    }.id(model.page)
                } else if let tracing = model.tracing {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 19) {
                            pageHeader(tracing)
                            switch model.page {
                            case .report: ReportView(model: model, tracing: tracing, width: geo.size.width - 50)
                            case .waveform: WaveformWorkspace(model: model, tracing: tracing)
                            case .beats: BeatDataPage(model: model)
                            case .variability: HRVPage(model: model)
                            case .findings: FindingsPage(model: model)
                            case .references: EvidencePage()
                            case .profile, .ai: EmptyView()
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                         .padding(.horizontal, 25).padding(.top, 18).padding(.bottom, 24)
                    }.id(model.page)
                } else if model.page == .references {
                    ScrollView { VStack(alignment: .leading, spacing: 22) {
                        pageHeader(nil); EvidencePage()
                    }.padding(25) }
                } else if let record = model.record {
                    VStack(spacing: 14) {
                        Image(systemName: "doc.text.magnifyingglass").font(.system(size: 40)).foregroundStyle(Theme.accent)
                        Text("这份 PDF 无法自动读取波形").font(.title2.weight(.semibold))
                        Text(record.importNote ?? "请使用「健康」App 导出的原始 PDF。").font(.callout).foregroundStyle(Theme.muted)
                        HStack {
                            Button("查看原始 PDF") { model.showingPDF = true }.buttonStyle(PillButtonStyle())
                            Button("选择其他 PDF") { pickingFile = true }.buttonStyle(PillButtonStyle(primary: true))
                        }
                    }.padding(28).card().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else { welcome }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background.ignoresSafeArea()).foregroundStyle(Theme.ink).tint(Theme.accent)
        .overlay(alignment: .top) {
            if model.isLoading {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在读取波形并分析心搏…").font(.callout)
                }.padding(.horizontal, 18).padding(.vertical, 10).background(.regularMaterial, in: Capsule()).padding(.top, 7)
            }
        }
        .overlay {
            if isDropTarget {
                RoundedRectangle(cornerRadius: 19).strokeBorder(Theme.accent, style: .init(lineWidth: 2, dash: [8, 6]))
                    .padding(8).allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: { $0.isFileURL && $0.pathExtension.lowercased() == "pdf" }) else { return false }
            model.open(url); return true
        } isTargeted: { isDropTarget = $0 }
        .fileImporter(isPresented: $pickingFile, allowedContentTypes: [.pdf]) { result in
            switch result {
            case .success(let url): model.open(url)
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { model.openError = error.localizedDescription }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .chooseECGPDF)) { _ in pickingFile = true }
        .alert("无法读取文件", isPresented: Binding(get: { model.openError != nil }, set: { if !$0 { model.openError = nil } })) {
            Button("好", role: .cancel) { model.openError = nil }
        } message: { Text(model.openError ?? "") }
        .sheet(isPresented: $model.showingPDF) {
            if let record = model.record {
                VStack(spacing: 0) {
                    HStack {
                        Label("原始 PDF", systemImage: "doc.text").font(.headline); Spacer()
                        Button("完成") { model.showingPDF = false }.keyboardShortcut(.cancelAction)
                    }.padding(14)
                    Divider()
                    PDFSourceView(data: record.data).id(record.key)
                }.frame(minWidth: 760, minHeight: 565)
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "waveform.path.ecg").font(.system(size: 24, weight: .medium))
                    .foregroundStyle(Theme.sidebar).frame(width: 37, height: 37)
                    .background(Theme.sidelight, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                Text("心电研读").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
            }.padding(.leading, 5).padding(.bottom, 37)
            Text("工作台").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.sideText).padding(.leading, 11).padding(.bottom, 9)
            ForEach([WorkbenchPage.report, .waveform, .beats, .variability, .findings, .ai]) { nav($0) }
            Rectangle().fill(.white.opacity(0.12)).frame(height: 1).padding(.horizontal, 9).padding(.vertical, 15)
            nav(.profile)
            nav(.references)
            Spacer()
            if let _ = model.record {
                Button { model.showingPDF = true } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "doc.text").frame(width: 18); Text("原始 PDF"); Spacer()
                        Image(systemName: "arrow.up.right").font(.system(size: 10))
                    }.font(.system(size: 12, weight: .medium)).padding(.horizontal, 10).frame(height: 34).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(Theme.sideText)
            }
            Rectangle().fill(.white.opacity(0.12)).frame(height: 1).padding(.horizontal, 9).padding(.vertical, 12)
            HStack(spacing: 7) {
                Circle().fill(model.saveState == .failed ? Theme.sideWarning : Theme.sideStatus).frame(width: 7, height: 7)
                Text(model.saveState == .failed ? "修订保存异常" : (model.saveState == .saved ? "修订已保存在本机" : "本机离线分析"))
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.sideText)
            }.padding(.leading, 12)
        }.padding(.horizontal, 11).padding(.top, 24).padding(.bottom, 22).frame(maxHeight: .infinity)
        .background(Theme.sidebar.ignoresSafeArea())
    }

    private func nav(_ page: WorkbenchPage) -> some View {
        let active = page == model.page
        let available = model.tracing != nil || page == .references || page == .report || page == .profile || page == .ai
        return Button {
            if page != .waveform { model.setEditing(false) }
            model.page = page
        } label: {
            HStack(spacing: 11) {
                Image(systemName: page.icon).font(.system(size: 15, weight: active ? .semibold : .regular)).frame(width: 18)
                Text(page.rawValue).font(.system(size: 13, weight: active ? .semibold : .medium))
                Spacer()
                if active { Circle().fill(Theme.accent).frame(width: 5, height: 5) }
            }.padding(.horizontal, 11).frame(height: 37)
                .background(active ? Theme.sidelight : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(active ? Theme.sidebar : Theme.sideText)
         .opacity(available ? 1 : 0.53).disabled(!available).padding(.bottom, 3)
    }

    private func pageHeader(_ tracing: Tracing?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "applewatch"); Text("Apple Watch ECG"); Image(systemName: "chevron.right").font(.system(size: 8))
                Text(model.page == .profile ? "我的资料" : (model.record?.name ?? model.page.rawValue)).lineLimit(1).truncationMode(.middle)
                Spacer()
            }.font(.system(size: 11)).foregroundStyle(Theme.muted)
            HStack(alignment: .center, spacing: 10) {
                Text(model.page == .report ? "心电分析报告" : model.page.rawValue)
                    .font(.system(size: 33, weight: .semibold)).tracking(-1)
                Spacer()
                Button { pickingFile = true } label: { Label("导入 PDF", systemImage: "plus") }
                    .buttonStyle(PillButtonStyle(primary: true))
            }
            if let t = tracing {
                HStack(spacing: 14) {
                    Label(t.calibration.lead, systemImage: "waveform.path.ecg")
                    Label("\(formatted(t.duration)) 秒", systemImage: "clock")
                    Text("\(formatted(t.calibration.sampleRate)) Hz")
                    Text("\(formatted(t.calibration.millimetersPerSecond)) mm/s")
                    Text("\(formatted(t.calibration.millimetersPerMillivolt)) mm/mV")
                }.font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.muted)
            }
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 22) {
            Label("Apple Watch ECG", systemImage: "applewatch").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.muted)
            VStack(alignment: .leading, spacing: 11) {
                Text("读懂这份心电图").font(.system(size: 42, weight: .semibold)).tracking(-1.3)
                Text("导入 iPhone「健康」App 导出的心电图 PDF，查看节律初读、逐搏测量和自动端点。")
                    .font(.system(size: 15)).foregroundStyle(Theme.muted)
            }
            HStack(spacing: 25) {
                VStack(alignment: .leading, spacing: 13) {
                    Image(systemName: "doc.badge.plus").font(.system(size: 30, weight: .light)).foregroundStyle(Theme.accent)
                    Text("将 PDF 拖到这里").font(.system(size: 22, weight: .semibold))
                    Button { pickingFile = true } label: { Label("选择心电图 PDF", systemImage: "folder") }
                        .buttonStyle(PillButtonStyle(primary: true))
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(spacing: 9) {
                    Image(systemName: "waveform.path.ecg.rectangle").font(.system(size: 66, weight: .thin)).foregroundStyle(Theme.accentInk)
                    HStack(spacing: 9) { ToneDot(color: Theme.sage, title: "P"); ToneDot(color: Theme.slate, title: "QRS"); ToneDot(color: Theme.clay, title: "T") }
                }.padding(.horizontal, 22).accessibilityHidden(true)
            }.padding(27).frame(minHeight: 185).background(Theme.accentWash, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            HealthScoreCard(model: model)
            Label("文件和修订保存在此 Mac。", systemImage: "lock").font(.callout).foregroundStyle(Theme.muted)
        }.padding(34).frame(maxWidth: 770, alignment: .leading).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct PDFSourceView: NSViewRepresentable {
    let data: Data
    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.document = PDFDocument(data: data)
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.backgroundColor = .windowBackgroundColor
        return view
    }
    func updateNSView(_ view: PDFView, context: Context) {}
}
