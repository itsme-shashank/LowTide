import SwiftUI

extension AppStore {
    // MARK: Lists

    func groups(_ area: CleanArea) -> [JunkGroup] {
        switch area {
        case .everyday: everyday
        case .developer: developer
        case .everything: everyday + developer
        }
    }

    func binding(_ area: CleanArea) -> Binding<[JunkGroup]> {
        Binding {
            area == .developer ? self.developer : self.everyday
        } set: { groups in
            if area == .developer { self.developer = groups } else { self.everyday = groups }
        }
    }

    func ticked(_ area: CleanArea) -> Double { groups(area).reduce(0) { $0 + $1.ticked } }

    // MARK: Cleaning

    /// Cleans what's ticked. Things that can't be put back only go when the person agreed to it.
    func clean(_ area: CleanArea, keep: Bool, includeGoneForGood: Bool, progress: @escaping @MainActor @Sendable (Double) -> Void) async -> [CleanupRecord] {
        guard !isBusy else { return [] }
        isBusy = true
        let plan = CleanupPlan(groups(area), includeGoneForGood: includeGoneForGood)
        let made = if let caretaker { await caretaker.clean(plan, keep: keep) { value in Task { @MainActor in progress(value) } } } else { await actOut(plan, keep: keep, progress) }
        let gone = Set(plan.groups.flatMap { $0.items.map(\.id) })
        for index in everyday.indices { everyday[index].items.removeAll { gone.contains($0.id) } }
        for index in developer.indices { developer[index].items.removeAll { gone.contains($0.id) } }
        await settle()
        return made
    }

    /// Reads the records and the free space again after a change, and scans quietly.
    private func settle() async {
        isBusy = false
        guard let caretaker else { return }
        records = await caretaker.cleaner.records
        if let space = caretaker.around.readSpace() { withAnimation(Motion.tide) { self.space = space } }
        refresh()
    }

    func putBack(_ record: CleanupRecord) async {
        guard let caretaker else { return mark([record.id], .putBack) }
        guard !isBusy else { return }
        isBusy = true
        let after = await caretaker.cleaner.putBack(record.id)
        for item in record.items { trashed[item.from] = nil }
        await settle()
        if let after, !after.skipped.isEmpty {
            let title = switch after.state {
            case .putBack: "Nearly everything is back"
            case .freed: "It isn't in the Trash any more"
            default: "Some things are still in the Trash"
            }
            notice = Notice(title: title, detail: reasons(after.skipped))
        } else if let after, !after.replaced.isEmpty {
            let what = after.replaced.count > 1 ? "Newer files had appeared in \(count(after.replaced.count, "place"))" : "\(name(after.replaced[0])) had made newer files"
            notice = Notice(title: "The newer versions are in the Trash", detail: "\(what) since the cleanup. They made room for the ones you put back, and LowTide won't delete them.")
        }
    }

    func freeNow(_ ids: Set<CleanupRecord.ID>) async {
        guard let caretaker else { return mark(ids, .freed) }
        guard !isBusy else { return }
        isBusy = true
        var left: [CleanupRecord.Skipped] = []
        for id in ids { left += await caretaker.cleaner.freeNow(id)?.skipped ?? [] }
        await settle()
        if !left.isEmpty { notice = Notice(title: "Some things are still in the Trash", detail: "Apps from the App Store belong to macOS, so only Finder may delete them. Empty the Trash in the Dock to free their space.") }
    }

    /// "Spotify: The app is open." and "3 items: Changed since the scan."
    func reasons(_ skipped: [CleanupRecord.Skipped]) -> String {
        Dictionary(grouping: skipped, by: \.why.reason).sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.prefix(4).map { reason, items in
            "\(items.count > 1 ? count(items.count, "item") : name(items[0].path)): \(reason)"
        }.joined(separator: "\n")
    }

    /// Many folders are named after an app's ID, which says little to most people.
    private func name(_ path: String) -> String { apps.first { $0.id == path.lastPathName }?.name ?? path.lastPathName }

    // MARK: Files and folders someone picked

    func trash(_ chosen: [BigFile]) async {
        guard !chosen.isEmpty, helper() != nil else { return }
        await trash(chosen.map { ($0.id, $0.frees) }, title: chosen.count == 1 ? chosen[0].name : "\(chosen.count) large files", parts: chosen.prefix(3).map(\.name))
    }

    func trash(_ node: StorageNode) async {
        guard let path = node.path, helper() != nil else { return }
        await trash([(path, node.bytes)], title: node.name, parts: ["chosen on the storage map"])
    }

    private func trash(_ files: [(path: String, bytes: Int64)], title: String, parts: [String]) async {
        guard let caretaker, !isBusy else { return }
        isBusy = true
        let record = await caretaker.trash(files, title: title, parts: parts)
        withAnimation(Motion.settle) {
            for item in record?.items ?? [] { trashed[item.from] = .now }
            self.files.removeAll { trashed[$0.id] != nil }
        }
        await settle()
        if record == nil { notice = Notice(title: "Nothing was moved", detail: "It's already gone.") }
        if let skipped = record?.skipped, !skipped.isEmpty { notice = Notice(title: skipped.count == files.count ? "Nothing was moved" : "Some files stayed where they are", detail: reasons(skipped)) }
    }

    // MARK: Never touch

    func addProtectedFolders() {
        if helper() != nil { protect(ThisMac.chooseFolders()) }
    }

    func protect(_ folders: [String]) {
        guard let caretaker else { return }
        let new = folders.filter { folder in !neverTouch.contains { $0.path == folder } }
        guard !new.isEmpty else { return }
        withAnimation(Motion.settle) { neverTouch += new.map { ProtectedFolder(path: $0, bytes: 0) } }
        saveProtected(caretaker)
    }

    func stopProtecting(_ folder: ProtectedFolder) {
        withAnimation(Motion.settle) { neverTouch.removeAll { $0.id == folder.id } }
        if let caretaker { saveProtected(caretaker) }
    }

    private func saveProtected(_ caretaker: Caretaker) {
        if !caretaker.protect(neverTouch.map(\.path)) {
            notice = Notice(title: "This couldn't be saved", detail: "LowTide keeps to it until you quit, but forgets it after that. Your disk may be full. Free some space and try again.")
        }
        lookAgain()
    }

    // MARK: Photos

    /// True after the person asked LowTide to look in the Photos app too, and macOS agreed.
    var usesPhotosApp: Bool { defaults.bool(forKey: "looksInPhotos") && PhotosApp.isAllowed }

    func lookInPhotos() async {
        if PhotosApp.isRefused { return ThisMac.openPhotosSettings() }
        guard await PhotosApp.ask() else { return }
        defaults.set(true, forKey: "looksInPhotos")
        lookCloser()
    }
}
