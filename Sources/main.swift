import AppKit

let app = NSApplication.shared
let files = FileController()
let delegate = ApplicationDelegate()
app.delegate = delegate
#if SELFTEST
    Menus.install(delegate)
    try SelfTests.run()
#else
    app.setActivationPolicy(.regular)
    Menus.install(delegate)
    app.run()
#endif
