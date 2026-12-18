import Foundation
@testable import Repforge

/// A small, made-up schema v10 backup (no personal data). Times are milliseconds since 1970.
/// 1_700_000_000_000 = 2023-11-14 22:13:20 UTC.
enum Fixture {
    static func json(schema: Int = 10, format: String = BackupValidator.format, extraStore: Bool = false,
                     setDate: String = "2023-11-14", sessionStatus: String = "running",
                     activity: String = "strength-training", secondRunning: Bool = false,
                     setSession: String = "s1", duplicateSet: Bool = false) -> Data {
        let running = sessionStatus == "running"
        let session = running
            ? #"{"id":"s1","activityTypeId":"\#(activity)","source":"timer","status":"running","startedAtMs":1700000000000,"startedLocalDate":"2023-11-14","timeZoneOffsetMinutes":0,"notes":"","runningKey":"active","createdAt":1700000000000,"updatedAt":1700000000000}"#
            : #"{"id":"s1","activityTypeId":"\#(activity)","source":"timer","status":"completed","startedAtMs":1700000000000,"endedAtMs":1700003600000,"startedLocalDate":"2023-11-14","timeZoneOffsetMinutes":0,"endedOffsetMinutes":0,"notes":"","createdAt":1700000000000,"updatedAt":1700003600000}"#
        let second = secondRunning
            ? #",{"id":"s2","activityTypeId":"strength-training","source":"timer","status":"running","startedAtMs":1700000000000,"startedLocalDate":"2023-11-14","timeZoneOffsetMinutes":0,"notes":"","runningKey":"active","createdAt":1700000000000,"updatedAt":1700000000000}"#
            : ""
        let set = #"{"id":"t1","exerciseId":"e1","workoutId":"w1","sessionId":"\#(setSession)","reps":8,"weightValue":"62.5","weightUnit":"kg","performedAtMs":1700000100000,"performedLocalDate":"\#(setDate)","timeZoneOffsetMinutes":0,"timeZone":"UTC","notes":"","createdAt":1700000100000,"updatedAt":1700000100000}"#
        let sets = duplicateSet ? set + "," + set : set
        let extra = extraStore ? #","photos":[]"# : ""
        let text = """
        {"format":"\(format)","formatVersion":\(schema),"schemaVersion":\(schema),"appVersion":"0.0.0-test","exportedAt":"2026-01-02T03:04:05.000Z",
         "data":{
          "workouts":[{"id":"w1","name":"Push","description":"","sortOrder":0,"color":"#ff453a","createdAt":1,"updatedAt":1}],
          "exercises":[{"id":"e1","name":"Bench Press","defaultPrescriptionText":"3x8","sortOrder":0,"muscleIds":["chest","c1"],"restSeconds":90,"createdAt":1,"updatedAt":1},
                       {"id":"e2","name":"Old Curl","defaultPrescriptionText":"","sortOrder":1,"archivedAt":5,"createdAt":1,"updatedAt":5}],
          "workoutExercises":[{"id":"m1","workoutId":"w1","exerciseId":"e1","sortOrder":0,"prescriptionText":""}],
          "sessions":[\(session)\(second)],
          "sets":[\(sets)],
          "settings":[{"id":"preferences","unit":"lb","dismissedTipIds":[],"updatedAt":1,"restSeconds":120}],
          "importRecords":[],
          "customMuscles":[{"id":"c1","name":"Rotator Cuff","createdAt":1,"updatedAt":1}],
          "bodyWeights":[{"id":"b1","value":"80.5","unit":"kg","measuredAtMs":1700000000000,"measuredLocalDate":"2023-11-15","timeZoneOffsetMinutes":-120,"createdAt":1,"updatedAt":1}]\(extra)
         }}
        """
        return Data(text.utf8)
    }

    static func backup() throws -> Backup { try BackupValidator.parse(json()) }
}
