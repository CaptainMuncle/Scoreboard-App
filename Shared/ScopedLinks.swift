import Foundation

/// SCOPED's web addresses, in one place so the apps always match the website.
/// scopedsports.com is the public site (with the watch page for parents and players);
/// app.scopedsports.com is the coach web app, the same product as SCOPED Vision on the phone.
enum ScopedLinks {
    static let site = URL(string: "https://scopedsports.com")!
    static let coachWebApp = URL(string: "https://app.scopedsports.com")!
    /// Parents and players follow a game here. Opened bare, it plays a sample game.
    static let watchPage = URL(string: "https://scopedsports.com/watch")!
    static let privacy = URL(string: "https://scopedsports.com/privacy")!
    /// Play creator (its own web app for now).
    static let playCreator = URL(string: "https://playcreator-five.vercel.app")!
}
