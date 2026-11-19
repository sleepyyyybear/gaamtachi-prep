import CloudKit
import Flutter

/// Channel `gaamtachi/cloudkit`: the backup files in the app's PRIVATE CloudKit database.
/// Written from Apple's CloudKit documentation and not compiled or run.
///
/// One record of type `BackupFile` per file: record name = file name, field `data` = CKAsset.
/// Needs the iCloud capability with CloudKit and a container (for example
/// `iCloud.com.gaamtachi.gaamtachi`) in Xcode. In the CloudKit Console, make `BackupFile`
/// queryable by `recordName` (list) before the first release build; the development
/// environment creates the type automatically on first save.
///
///   list()                        -> [String]
///   read(name)                    -> FlutterStandardTypedData or nil
///   write(name, bytes, overwrite) -> nil, or error code `name_taken`
///   delete(name)                  -> nil
/// Error codes: `no_account`, `quota`, `network`, `cloudkit`.
final class CloudKitChannel {
    private let db: CKDatabase
    private let recordType = "BackupFile"

    static func register(messenger: FlutterBinaryMessenger, container: String? = nil) {
        let c = container.map { CKContainer(identifier: $0) } ?? CKContainer.default()
        let channel = FlutterMethodChannel(name: "gaamtachi/cloudkit", binaryMessenger: messenger)
        let impl = CloudKitChannel(db: c.privateCloudDatabase)
        channel.setMethodCallHandler { call, result in impl.handle(call, result) }
    }

    init(db: CKDatabase) { self.db = db }

    private func fail(_ error: Error, _ result: @escaping FlutterResult) {
        let code: String
        if let e = error as? CKError {
            switch e.code {
            case .notAuthenticated: code = "no_account"
            case .quotaExceeded: code = "quota"
            case .networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited: code = "network"
            default: code = "cloudkit"
            }
        } else { code = "cloudkit" }
        result(FlutterError(code: code, message: error.localizedDescription, details: nil))
    }

    func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "list":
            var names: [String] = []
            func page(_ cursor: CKQueryOperation.Cursor?) {
                let op = cursor.map { CKQueryOperation(cursor: $0) }
                    ?? CKQueryOperation(query: CKQuery(recordType: recordType, predicate: NSPredicate(value: true)))
                op.desiredKeys = []
                op.recordMatchedBlock = { id, _ in names.append(id.recordName) }
                op.queryResultBlock = { r in
                    switch r {
                    case .success(let next):
                        if let next = next { page(next) } else { result(names) }
                    case .failure(let e): self.fail(e, result)
                    }
                }
                db.add(op)
            }
            page(nil)
        case "read":
            guard let name = args["name"] as? String else { return result(FlutterError(code: "bad_args", message: nil, details: nil)) }
            db.fetch(withRecordID: CKRecord.ID(recordName: name)) { record, error in
                if let e = error as? CKError, e.code == .unknownItem { return result(nil) }
                if let e = error { return self.fail(e, result) }
                guard let url = (record?["data"] as? CKAsset)?.fileURL, let d = try? Data(contentsOf: url) else { return result(nil) }
                result(FlutterStandardTypedData(bytes: d))
            }
        case "write":
            guard let name = args["name"] as? String, let bytes = args["bytes"] as? FlutterStandardTypedData else {
                return result(FlutterError(code: "bad_args", message: nil, details: nil))
            }
            let overwrite = args["overwrite"] as? Bool ?? false
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            do { try bytes.data.write(to: tmp) } catch { return fail(error, result) }
            let save: (CKRecord) -> Void = { record in
                record["data"] = CKAsset(fileURL: tmp)
                let op = CKModifyRecordsOperation(recordsToSave: [record], recordIDsToDelete: nil)
                // Without overwrite a record that already exists is refused, not replaced.
                op.savePolicy = overwrite ? .allKeys : .ifServerRecordUnchanged
                op.modifyRecordsResultBlock = { r in
                    try? FileManager.default.removeItem(at: tmp)
                    switch r {
                    case .success: result(nil)
                    case .failure(let e):
                        if let ck = e as? CKError, ck.code == .serverRecordChanged || ck.code == .partialFailure,
                           !overwrite {
                            result(FlutterError(code: "name_taken", message: nil, details: nil))
                        } else { self.fail(e, result) }
                    }
                }
                self.db.add(op)
            }
            db.fetch(withRecordID: CKRecord.ID(recordName: name)) { existing, error in
                if let e = error as? CKError, e.code == .unknownItem {
                    save(CKRecord(recordType: self.recordType, recordID: CKRecord.ID(recordName: name)))
                } else if let e = error {
                    try? FileManager.default.removeItem(at: tmp)
                    self.fail(e, result)
                } else if overwrite, let existing = existing {
                    save(existing)
                } else {
                    try? FileManager.default.removeItem(at: tmp)
                    result(FlutterError(code: "name_taken", message: nil, details: nil))
                }
            }
        case "delete":
            guard let name = args["name"] as? String else { return result(FlutterError(code: "bad_args", message: nil, details: nil)) }
            db.delete(withRecordID: CKRecord.ID(recordName: name)) { _, error in
                if let e = error as? CKError, e.code != .unknownItem { return self.fail(e, result) }
                result(nil)
            }
        default:
            result(FlutterMethodNotImplemented)
        }
    }
}
