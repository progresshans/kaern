import AppKit

// Started by ssh as its asker (`GitAskpass`): hand the question to the running Kaern, print the answer, end here.
AskpassClient.runIfAsked()
#if DEBUG
// The build the flow checks start is for test sessions only.
TestSession.endUnlessTesting()
#endif

// Kaern runs on the AppKit app lifecycle: it creates its windows itself from its session file,
// and its menus are AppKit menus validated against the current window (see `MainMenu`).
let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.run()
