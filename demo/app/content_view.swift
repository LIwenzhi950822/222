import SwiftUI
import UIKit
private struct DylibExperimentView: View {
    @State private var processName = ""
    @State private var path = ""
    @State private var running = false
    @State private var result = "目标应用必须已运行；dylib 必须位于目标沙盒可以读取的位置。"

    private var normalizedName: String {
        processName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var nameByteCount: Int {
        normalizedName.utf8.count
    }

    private var canRun: Bool {
        !running && !normalizedName.isEmpty && nameByteCount <= 16 &&
            path.hasPrefix("/") && path.count > 1 && !path.utf8.contains(0)
    }

    var body: some View {
        Form {
            Section("目标进程") {
                TextField("请输入内核进程名（不是 Bundle ID）", text: $processName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if nameByteCount > 16 {
                    Text("进程名不能超过 16 字节，当前为 \(nameByteCount) 字节。")
                        .font(.caption).foregroundStyle(.red)
                }
            }
            Section("动态库绝对路径") {
                TextField("例如：/var/mobile/…/Inject.dylib", text: $path)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.caption)
            }
            Section {
                Text(result).font(.footnote)
                Text("程序会根据进程名自动查找 PID，并自动检查目标线程。内核进程名可能被截断为 16 字节。")
                    .font(.caption).foregroundStyle(.secondary)
                if running { ProgressView("正在处理…") }
                Button("开始加载 dylib") { run() }
                    .disabled(!canRun)
            }
        }
        .navigationTitle("动态库加载")
    }

    private func run() {
        guard canRun else { return }
        running = true
        result = "正在按进程名查找目标…"
        RemoteLibraryRun(-1, normalizedName, path, -1) { phase in
            DispatchQueue.main.async {
                result = RemoteCallStatus()
                if phase == .done || phase == .failed { running = false }
            }
        }
    }
}

struct ContentView: View {
    private enum Phase: Int {
        case idle = 0
        case kaslr = 1
        case exploit = 2
        case find = 3
        case remote = 4        // remotecall'ing... (1/3)
        case done = 5
        case failed = 6
        case remote2 = 7       // remotecall'ing... (2/3)
        case remote3 = 8       // remotecall'ing... (3/3)
    }

    @State private var phase: Phase = .idle

    private var title: String {
        switch phase {
        case .idle: return "开始注入"
        case .failed: return "未能完成 · 请重启后重试"
        case .kaslr: return "正在解析设备..."
        case .exploit: return "正在准备访问..."
        case .find: return "正在连接 SpringBoard..."
        case .remote: return "正在注入（1/3）..."
        case .remote2: return "正在注入（2/3）..."
        case .remote3: return "正在注入（3/3）..."
        case .done: return "注入完成"
        }
    }

    private var isEnabled: Bool {
        phase == .idle || phase == .done || phase == .failed
    }

    private var isBlue: Bool {
        phase == .idle || phase == .done
    }

    var body: some View {
        VStack {
            Spacer()
            Image(systemName: phase == .done ? "checkmark.circle" : "square.layers.3d.up")
                .font(.system(size: 54))
                .foregroundStyle(.tint)
                .padding(.bottom, 20)
            Button(action: run) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .foregroundColor(isBlue ? .blue : .primary)
                    .multilineTextAlignment(.center)
            }
            .buttonStyle(.plain)
            .disabled(!isEnabled)
            Text(phase == .idle ?
                 "仅限 Terminus Demo 已适配的设备和系统构建号" : RemoteCallStatus())
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
                .padding(.top, 20)
            Spacer()
            Text("仅用于你自己的设备 · 浮层可通过重启移除")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .padding(.bottom)
        }
        .navigationTitle("SB Injector")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            NavigationLink("Dylib 实验") { DylibExperimentView() }
        }
        .onAppear {
            if CommandLine.arguments.contains("--auto-run") {
                // Give the first frame a moment to render before starting.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    run()
                }
            }
        }
    }

    private func run() {
        guard isEnabled else { return }
        phase = .kaslr
        // Long exploit phases: keep the display from sleeping mid-run.
        UIApplication.shared.isIdleTimerDisabled = true
        RemoteCallRun { newPhase in
            DispatchQueue.main.async {
                if let mapped = Phase(rawValue: Int(newPhase.rawValue)) {
                    phase = mapped
                    if mapped == .failed {
                        UIApplication.shared.isIdleTimerDisabled = false
                    } else if mapped == .done {
                        // Drop to the Home Screen so the SpringBoard overlay
                        // is what remains on screen, then exit the app.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                            UIApplication.shared.perform(
                                NSSelectorFromString("suspend"))
                            DispatchQueue.main.asyncAfter(
                                deadline: .now() + 0.5) {
                                exit(0)
                            }
                        }
                    }
                }
            }
        }
    }
}
