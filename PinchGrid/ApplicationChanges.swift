import AppKit

// Watch application directories, not individual apps. An update often removes the
// old bundle before renaming its replacement, so wait for a short quiet period.
final class ApplicationChanges {
    private var sources=[DispatchSourceFileSystemObject]()
    private var pending:DispatchWorkItem?
    private var onChange:(()->Void)?
    private var fallback:Timer?

    func start(paths:[String]?=nil,onChange:@escaping ()->Void) {
        self.onChange=onChange
        let fm=FileManager.default
        for path in paths ?? ["/Applications",fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path] {
            let fd=Darwin.open(path,O_EVTONLY | O_CLOEXEC)
            guard fd>=0 else {continue}
            let source=DispatchSource.makeFileSystemObjectSource(fileDescriptor:fd,eventMask:[.write,.rename,.delete],queue:.main)
            source.setEventHandler { [weak self] in self?.schedule() }
            source.setCancelHandler { Darwin.close(fd) }
            sources.append(source)
            source.resume()
        }
        let events=NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification,NSWorkspace.didUnmountNotification] {
            events.addObserver(self,selector:#selector(volumeChanged(_:)),name:name,object:nil)
        }
        // Catch nested directories and bundles that finish copying under the same name.
        let timer=Timer(timeInterval:15,repeats:true) { [weak self] _ in
            if NSApp.keyWindow is LauncherWindow {self?.schedule()}
        }
        timer.tolerance=2
        RunLoop.main.add(timer,forMode:.common)
        fallback=timer
    }
    @objc private func volumeChanged(_ event:Notification) {schedule()}
    func schedule() {
        pending?.cancel()
        let task=DispatchWorkItem { [weak self] in self?.onChange?() }
        pending=task
        DispatchQueue.main.asyncAfter(deadline:.now()+0.45,execute:task)
    }
    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        pending?.cancel();fallback?.invalidate()
        sources.forEach{$0.cancel()}
    }
}
