import AppKit
let app = NSWorkspace.shared.frontmostApplication
print((app?.bundleIdentifier ?? "?") + " | " + (app?.localizedName ?? "?"))
