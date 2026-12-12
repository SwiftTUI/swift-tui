public import SwiftTUIRuntime

#if os(Android)
  import Android
#endif

extension RuntimeIssueSink {
  /// Reports to the Android log under the tag `SwiftTUI`, the default
  /// destination of the Android host. Read it with:
  ///
  /// ```sh
  /// adb logcat -s SwiftTUI
  /// ```
  ///
  /// A build of this host for another platform, such as one for its tests,
  /// reports to ``SwiftTUIRuntime/RuntimeIssueSink/runLog``.
  public static var logcat: RuntimeIssueSink {
    RuntimeIssueSink { issue in AndroidIssueLog.write(issue) }
  }
}

/// Every issue of the Android host goes through here. The frame encoder calls
/// it from the thread that copies a frame, where no sink can run.
enum AndroidIssueLog {
  static func write(_ issue: RuntimeIssue) {
    #if os(Android)
      let priority = issue.severity == .error ? ANDROID_LOG_ERROR : ANDROID_LOG_WARN
      _ = unsafe __android_log_write(Int32(priority.rawValue), "SwiftTUI", issue.description)
    #else
      RunLog.current.report(issue)
    #endif
  }
}
