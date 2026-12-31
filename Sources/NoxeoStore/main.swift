import Foundation

// launchd starts the same signed binary for the background check, so both share identity, settings and permissions.
if CommandLine.arguments.contains("--background-check") {
    await BackgroundCheck.run()
} else {
    StoreApp.main()
}
