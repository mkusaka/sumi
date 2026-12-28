import Darwin
import Foundation

extension Library {
    /// Best-effort cleanup of a cancelled recording reservation. Never recursively
    /// delete a directory: the writer may have created a file after cancellation.
    func discardEmpty(_ clip: Clip) {
        guard clip.video, pendingFolders.contains(clip.folder),
              UUID(uuidString: clip.id) != nil,
              clip.folder.deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path
        else { return }
        let descriptor = Darwin.open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard descriptor >= 0 else { return }
        defer { Darwin.close(descriptor) }
        if unlinkat(descriptor, clip.id, AT_REMOVEDIR) == 0 || errno == ENOENT {
            forgetPending(clip.folder)
        }
    }
}
