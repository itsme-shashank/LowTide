import Foundation
import Testing

struct SafetyGuardTests {
    let everything = ["/**", "~/**"]

    @Test(arguments: [
        ("/a/b", "/a/*", true), ("/a/b/c", "/a/*", false), ("/a", "/a/*", false), ("/a/b/c/node_modules", "/a/**/node_modules", true),
        ("/a/node_modules", "/a/**/node_modules", true), ("/a/x.dmg", "/a/*.dmg", true), ("/a/x.dmg.part", "/a/*.dmg", false),
        ("/a/[x]/c", "/a/[x]/*", true), ("/ab/c", "/a/*", false), ("/a/b", "/a/B", false),
    ])
    func matchesPlaces(path: String, pattern: String, expected: Bool) {
        #expect(SafetyGuard.matches(path, pattern) == expected)
    }

    @Test(arguments: [
        "/System/Library/Caches/x", "/usr/bin/zip", "/Users", "/Users/tester", "/Users/tester/Library", "/Users/tester/Library/Keychains/login.keychain-db",
        "/Users/tester/Library/Messages/chat.db", "/Users/tester/.ssh/id", "/Users/tester/.ssh", "/Users/tester/Pictures/Photos Library.photoslibrary",
        "/Users/tester/Pictures/Photos Library.photoslibrary/originals/1.heic", "/Users/tester/Code/app/.git", "/Users/tester/Library/Mobile Documents/x",
        "/Users/tester/Library/Containers/com.1password.1password/Data", "/Users/tester/library/keychains", "/Users/tester/Library/Application Support/LowTide/cleanups.json",
        "/Users/tester/.gradle/gradle.properties", "/private/var/db/x", "/Users/tester/Library/Mail/V10",
    ])
    func neverTouches(path: String) {
        let guardian = SafetyGuard(places: Places(root: "", home: "/Users/tester"))
        #expect(throws: Refusal.neverTouched) { try guardian.checkPlace(path, approved: everything) }
    }

    @Test(arguments: ["/Users/tester/../other", "/Users/tester/./x", "relative", "/Users//tester", "/Users/tester/x/", "", "/"])
    func refusesOddPaths(path: String) {
        let guardian = SafetyGuard(places: Places(root: "", home: "/Users/tester"))
        #expect(throws: Refusal.notApproved) { try guardian.checkPlace(path, approved: everything) }
    }

    @Test func respectsProtectedFolders() {
        let guardian = SafetyGuard(places: Places(root: "", home: "/Users/tester"), protected: ["~/Projects/Mine"])
        for path in ["/Users/tester/Projects/Mine", "/Users/tester/Projects/Mine/node_modules", "/Users/tester/Projects", "/Users/tester/projects/mine/x"] {
            #expect(throws: Refusal.protectedByYou) { try guardian.checkPlace(path, approved: everything) }
        }
        #expect(throws: Never.self) { try guardian.checkPlace("/Users/tester/Projects/Mine too", approved: everything) }
    }

    @Test func noticesChangesAndLinks() throws {
        let mac = try FakeMac(), guardian = SafetyGuard(places: mac.places)
        try mac.file("~/Downloads/a.bin", kb: 5, changed: 10)
        let file = try mac.target("~/Downloads/a.bin")
        try guardian.check(file, approved: everything)
        try mac.file("~/Downloads/a.bin", kb: 6)
        #expect(throws: Refusal.changed) { try guardian.check(file, approved: everything) }

        try mac.file("~/Downloads/Folder/x.bin")
        let folder = try mac.target("~/Downloads/Folder")
        try FileManager.default.removeItem(at: mac.places.url("~/Downloads/Folder"))
        #expect(throws: Refusal.missing) { try guardian.check(folder, approved: everything) }
        try FileManager.default.createSymbolicLink(at: mac.places.url("~/Downloads/Folder"), withDestinationURL: mac.places.url("~/Documents"))
        #expect(throws: Refusal.isLink) { try guardian.check(folder, approved: everything) }

        // Something else that took the name isn't what the scan found, even when it looks the same.
        let files = FileManager.default
        for name in ["Twin", "twin.bin"] {
            let path = "~/Downloads/\(name)", inside = name == "Twin" ? path + "/x.bin" : path
            try mac.file(inside, kb: 5)
            let found = try mac.target(path), date = try files.attributesOfItem(atPath: mac.places.real(path))[.modificationDate] as Any
            try files.moveItem(at: mac.places.url(path), to: mac.places.url(path + " moved"))
            try mac.file(inside, kb: 5)
            try files.setAttributes([.modificationDate: date], ofItemAtPath: mac.places.real(path))
            #expect(throws: Refusal.changed) { try guardian.check(found, approved: everything) }
        }

        // A link higher up would lead somewhere else.
        try mac.file("~/Documents/Inside/y.bin")
        var sneaky = try mac.target("~/Documents/Inside/y.bin")
        sneaky.path = "/Users/tester/Downloads/Folder/Inside/y.bin"
        #expect(throws: Refusal.isLink) { try guardian.check(sneaky, approved: everything) }
    }
}
