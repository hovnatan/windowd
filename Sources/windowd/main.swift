// windowd: every app's windows, on every Space, in the order they were last
// used, and any one of them brought forward. README.md has the whole of it.
//
// Copyright (C) 2026 Hovnatan Karapetyan. GPL-3.0: see LICENSE.
import Foundation

let daemon = Daemon()
daemon.start()
RunLoop.main.run()
