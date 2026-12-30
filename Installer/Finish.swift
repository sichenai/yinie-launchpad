import AppKit

func stop(_ reason:String) -> Never {
    FileHandle.standardError.write(Data((reason+"\n").utf8))
    exit(1)
}

let args=CommandLine.arguments
guard args.count==4, ["open","install"].contains(args[3]), geteuid() != 0 else {
    stop("请使用 bash install.sh 安装。")
}
let name="一捏启动台"
let identifier="cc.sichenai.qingqi.preview"
let fm=FileManager.default
let apps=fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications",isDirectory:true)
let source=URL(fileURLWithPath:args[1],isDirectory:true).standardizedFileURL
let stage=source.deletingLastPathComponent()
let target=apps.appendingPathComponent(name+".app",isDirectory:true)
guard stage.deletingLastPathComponent().path==apps.path,
      stage.lastPathComponent.hasPrefix(".yinie."),
      source.resolvingSymlinksInPath().path==source.path,
      source.lastPathComponent==target.lastPathComponent,
      let app=Bundle(url:source), app.bundleIdentifier==identifier,
      app.infoDictionary?["CFBundleShortVersionString"] as? String==args[2],
      app.infoDictionary?["CFBundleDisplayName"] as? String==name,
      let binary=app.executableURL, binary.path==source.appendingPathComponent("Contents/MacOS/"+name).path,
      fm.isExecutableFile(atPath:binary.path) else {
    stop("安装路径、体验版标识、版本或可执行文件不匹配，已停止。")
}
if !NSRunningApplication.runningApplications(withBundleIdentifier:identifier).isEmpty {
    stop("已有体验版正在运行。请先确认其位置并退出，本次没有替换它。")
}
guard renamex_np(source.path,target.path,UInt32(RENAME_EXCL))==0 else {
    stop("无法安装到目标位置，未覆盖已有文件。"+String(cString:strerror(errno)))
}
print("已安装 \(name) \(args[2])  ·  \(target.path)")
if args[3]=="install" {exit(0)}

// Use Launch Services so the system applies its normal launch and permission checks.
let options=NSWorkspace.OpenConfiguration()
if let isolated=ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
   isolated==fm.homeDirectoryForCurrentUser.path {
    // Preserve an explicitly isolated test home across the Launch Services boundary.
    options.environment=["CFFIXED_USER_HOME":isolated, "HOME":isolated]
}
var running:NSRunningApplication?
NSWorkspace.shared.openApplication(at:target,configuration:options) { app,error in
    DispatchQueue.main.async {
        guard let app=app, app.bundleIdentifier==identifier,
              app.bundleURL?.standardizedFileURL.path==target.path else {
            stop("安装完成，但没有打开预期的应用。请保留系统安全设置。"+(error?.localizedDescription ?? ""))
        }
        running=app
    }
}
let limit=ProcessInfo.processInfo.systemUptime+25
while ProcessInfo.processInfo.systemUptime<limit {
    RunLoop.current.run(until:Date(timeIntervalSinceNow:0.1))
    if let app=running {
        if app.isTerminated {stop("已安装，但应用在启动时退出。")}
        if app.isFinishedLaunching {
            print("已确认从安装位置启动。PID=\(app.processIdentifier)")
            exit(0)
        }
    }
}
stop("安装已完成，尚未确认启动。请查看桌面提示，无需再次安装。")
