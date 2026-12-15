import Foundation
import YouTubeKit

// Unsandboxed, no hardened runtime: same driver and arguments as the app's headless path.
Task.detached { exit(await YTKProfile.runDriver()) }
dispatchMain()
