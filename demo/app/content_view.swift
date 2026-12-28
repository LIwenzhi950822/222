import SwiftUI
import UIKit
private struct DylibExperimentView: View {
    @State private var pid = ""
    @State private var bundleID = "com.netease.ctf"
    @State private var processName = "com.netease.ctf"
    @State private var threadIndex = ""
    @State private var path = ""
    @State private var running = false
    @State private var result = "目标需已运行；dylib 必须位于目标沙盒可读取的路径。"

    var body: some View {
        Form {
            Section("CTF 研究目标") {
                TextField("目标 Bundle ID", text: $bundleID)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("目标 PID", text: $pid).keyboardType(.numberPad)
                TextField("内核进程名（非线程名）", text: $processName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("线程序号（留空自动检查 0…7）", text: $threadIndex)
                    .keyboardType(.numberPad)
            }
            Section("动态库绝对路径") {
                TextField("/var/.../Inject.dylib", text: $path)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.caption)
            }
            Section {
                Text(result).font(.footnote)
                Text("Bundle ID 仅用于标识目标；PID 和内核进程名用于防止选错进程。")
                    .font(.caption).foregroundStyle(.secondary)
                if running { ProgressView() }
                Button("开始研究性加载") { run() }
                    .disabled(running || Int(pid) == nil ||
                        (!threadIndex.isEmpty && Int(threadIndex) == nil) ||
                        !path.hasPrefix("/"))
            }
        }
        .navigationTitle("Dylib 实验")
    }

    private func run() {
        guard let target = Int(pid), !running else { return }
        let selectedThread = threadIndex.isEmpty ? -1 : Int(threadIndex) ?? -2
        guard selectedThread >= -1, selectedThread <= 63 else { return }
        running = true
        result = "正在初始化…"
        RemoteLibraryRun(pid_t(target), processName, path, selectedThread) { phase in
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
