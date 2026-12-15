/// Which app this build is. The Bench Tools target sets BENCH_TOOLS in its build settings.
/// Screens that both apps still compile use this to hide parts that belong to the other app,
/// such as the camera tracking in SCOPED Vision.
enum AppFlavor {
    #if BENCH_TOOLS
    static let isBench = true
    #else
    static let isBench = false
    #endif

    /// Recording, tracking and the camera coach live in SCOPED Vision only.
    static var hasCamera: Bool { !isBench }
}
