/// The issues that a session has seen, each once, with a count of the repeats.
///
/// Two issues are the same when their ``RuntimeIssue/Key`` is: the code, the
/// reason and the view. The message and the detail do not take part, so a
/// terminal that sends garbage cannot make a distinct issue for every byte.
package struct RuntimeIssueTally: Sendable {
  package struct Entry: Sendable, Equatable {
    /// The first occurrence, with its detail.
    package var issue: RuntimeIssue
    /// How many times the issue occurred after the first.
    package var repeatCount: Int

    package init(issue: RuntimeIssue, repeatCount: Int = 0) {
      self.issue = issue
      self.repeatCount = repeatCount
    }
  }

  /// One entry for each distinct issue, in the order of the first occurrences.
  package private(set) var entries: [Entry] = []
  private var indices: [RuntimeIssue.Key: Int] = [:]

  package init() {}

  package var isEmpty: Bool { entries.isEmpty }

  /// The first occurrence of each distinct issue, in order.
  package var issues: [RuntimeIssue] { entries.map(\.issue) }

  /// Counts `issue`, and returns whether it is the first with its key.
  @discardableResult
  package mutating func record(_ issue: RuntimeIssue) -> Bool {
    let key = issue.key
    if let index = indices[key] {
      addRepeats(1, at: index)
      return false
    }
    indices[key] = entries.count
    entries.append(Entry(issue: issue))
    return true
  }

  /// Adds the count of another tally's entry.
  package mutating func merge(_ entry: Entry) {
    if let index = indices[entry.issue.key] {
      addRepeats(entry.repeatCount, at: index)
    } else {
      indices[entry.issue.key] = entries.count
      entries.append(entry)
    }
  }

  private mutating func addRepeats(_ count: Int, at index: Int) {
    let sum = entries[index].repeatCount.addingReportingOverflow(count)
    entries[index].repeatCount = sum.overflow ? .max : sum.partialValue
  }

  /// The entries that occurred more than once.
  package var repeated: [Entry] { entries.filter { $0.repeatCount > 0 } }

  /// Returns ``repeated`` and sets the counts back to zero. The issues stay
  /// known, so a later occurrence counts and is not a first one again.
  package mutating func takeRepeated() -> [Entry] {
    defer { for index in entries.indices { entries[index].repeatCount = 0 } }
    return repeated
  }
}
