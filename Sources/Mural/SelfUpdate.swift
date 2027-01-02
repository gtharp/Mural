import AppKit
import Security

/// Swaps this app for a newer release and restarts it.
enum SelfUpdate {
    struct Problem: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    /// False for development builds, and where macOS won't let this copy be replaced.
    static let isPossible: Bool = {
        let app = Bundle.main.bundleURL
        return app.pathExtension == "app" && !app.path.contains("/AppTranslocation/")
            && FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path)
            && (try? requirement()) != nil
    }()

    /// Downloads a zipped release, makes sure it comes from the same developer, and puts it
    /// where this app is. `isNewer` says whether its version should replace this one.
    static func install(_ download: URL, isNewer: @Sendable (String) -> Bool) async throws {
        guard download.scheme?.lowercased() == "https" else {
            throw Problem("The download address isn't secure.")
        }
        let files = FileManager.default, current = Bundle.main.bundleURL
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (zip, response) = try await session.download(from: download)
        defer { try? files.removeItem(at: zip) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }

        // On the same disk as the app, so the swap is a single step.
        let folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: current, create: true)
        defer { try? files.removeItem(at: folder) }
        try await run("/usr/bin/ditto", "-x", "-k", zip.path, folder.path)
        guard let new = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .first(where: { $0.pathExtension == "app" }) else { throw Problem("The download has no app in it.") }
        try verify(new, against: requirement(), isNewer: isNewer)
        _ = try files.replaceItemAt(current, withItemAt: new)
    }

    /// Opens the app that is now in this one's place, then quits.
    @MainActor static func relaunch() async throws {
        let options = NSWorkspace.OpenConfiguration()
        options.createsNewApplicationInstance = true
        _ = try await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: options)
        NSApp.terminate(nil)
    }

    /// Accepts only an intact app that meets `requirement` and is newer.
    static func verify(_ app: URL, against requirement: SecRequirement, isNewer: (String) -> Bool) throws {
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
        else { throw Problem("The download's signature isn't valid.") }
        guard let version = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String,
              isNewer(version) else { throw Problem("The download isn't newer than this version.") }
    }

    /// The same app from the same Apple developer account as the copy that is running.
    private static func requirement() throws -> SecRequirement {
        var me: SecCode?, mine: SecStaticCode?, info: CFDictionary?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyStaticCode(me, [], &mine) == errSecSuccess, let mine,
              SecCodeCopySigningInformation(mine, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let signing = info as? [CFString: Any],
              let team = signing[kSecCodeInfoTeamIdentifier] as? String,
              let id = signing[kSecCodeInfoIdentifier] as? String
        else { throw Problem("This copy wasn't signed by a developer account, so it can't update itself.") }
        return try requirement(id: id, team: team)
    }

    static func requirement(id: String, team: String) throws -> SecRequirement {
        var rule: SecRequirement?
        let text = "anchor apple generic and identifier \"\(id)\" and certificate leaf[subject.OU] = \"\(team)\""
        guard SecRequirementCreateWithString(text as CFString, [], &rule) == errSecSuccess, let rule
        else { throw Problem("This copy's signature can't be read.") }
        return rule
    }

    private static func run(_ tool: String, _ arguments: String...) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.terminationHandler = { proc in
                if proc.terminationStatus == 0 {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: Problem("The download is damaged."))
                }
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }
}
