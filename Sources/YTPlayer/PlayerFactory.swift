extension PlayerKind {
    /// The only place that names concrete backends; removing one means deleting its files, its case and its arm here.
    @MainActor func makeBackend() -> any PlayerBackend {
        switch self {
        case .embed: EmbedBackend()
        case .native: NativeVideoBackend()
        case .music: MusicBackend()
        }
    }
}
