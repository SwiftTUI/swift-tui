@_spi(Testing) import SwiftTUITestSupport
import Testing

@_spi(Testing) @testable import SwiftTUICore
@_spi(Runners) @testable import SwiftTUIRuntime
@testable import SwiftTUIViews

// Shared fixtures for the list-realization characterization suites: stage 0 of
// "Lists and lazy stacks: what matching SwiftUI entails (decision 8)" in org
// plan 2026-12-08-001 (items V13 and V14).
//
// The suites pin what the code does today, before any behaviour changes:
//
// - `ListRealizationCharacterizationTests`: `List` content shapes.
// - `TableRealizationCharacterizationTests`: `Table` content shapes.
// - `UnboundedRealizationCharacterizationTests`: no viewport on the axis.
// - `ListRowBehaviourCharacterizationTests`: selection tags, row state,
//   lifecycle, focus and ideal width.
//
// The stages the comments in those suites refer to are the plan's:
//
// 1. Tags behave as in SwiftUI; tag diagnostics move to realization.
// 2. The `usesIndexedDataSource` flag goes for single-`ForEach` content.
// 3. `List` and `Table` use the compositional source.
// 4. Section chrome joins the windowed line model.
// 5. The rows-per-element rule.
// 6. The unbounded-axis rule; `eagerLargeCollection` retires.

/// Records what a collection did with its rows: which row closures ran, and
/// which rows reported `onAppear`, `onDisappear`, a started task and a
/// cancelled task.
@MainActor
final class RealizationLog {
  private(set) var evaluations: [String] = []
  private(set) var appears: [String] = []
  private(set) var disappears: [String] = []
  private(set) var taskStarts: [String] = [] { didSet { taskEvents.notify() } }
  private(set) var taskCancels: [String] = [] { didSet { taskEvents.notify() } }
  private let taskEvents = MainActorConditionSignal()

  /// The rows that have appeared and have not disappeared since, in order.
  var mounted: [String] {
    var balance: [String: Int] = [:]
    for label in appears { balance[label, default: 0] += 1 }
    for label in disappears { balance[label, default: 0] -= 1 }
    return balance.filter { $0.value > 0 }.keys.sorted()
  }

  /// One row. A call counts as one evaluation of the row closure it is in.
  func row(_ label: String) -> some View {
    evaluations.append(label)
    return Text(label)
      .onAppear { self.appears.append(label) }
      .onDisappear { self.disappears.append(label) }
  }

  /// Suspends until the row tasks have reported at least `starts` starts and
  /// `cancels` cancellations. A task event resumes the wait; no clock does.
  func tasksReached(starts: Int, cancels: Int) async {
    await taskEvents.wait {
      self.taskStarts.count >= starts && self.taskCancels.count >= cancels
    }
  }

  /// A row that also owns a task. The task runs until it is cancelled.
  func taskRow(_ label: String) -> some View {
    row(label).task {
      self.taskStarts.append(label)
      await suspendUntilCancelled()
      if Task.isCancelled { self.taskCancels.append(label) }
    }
  }
}

/// One element of a test data set. Its label is a whole-word token (`r007`).
struct RealizationItem: Identifiable, Hashable, Sendable {
  var id: Int
  var label: String { setDPadded(id, "r") }
}

func realizationItems(_ count: Int, startingAt first: Int = 0) -> [RealizationItem] {
  (first..<(first + count)).map { RealizationItem(id: $0) }
}

/// How the rows of a collection reach the tree.
enum RowRealization: Equatable, Sendable {
  /// The collection resolves every row before layout and holds them as children.
  case eager
  /// The collection holds an indexed child source and layout asks it for rows.
  case indexed
}

/// What one content shape does today.
struct RealizationShape: Equatable, CustomStringConvertible {
  var realization: RowRealization
  /// The rows the collection reports.
  var rows: Int
  /// The header, footer and section-break items of a `List`.
  var chrome = 0
  /// The row closures that one render pass evaluates.
  var evaluated: Int
  /// The `onAppear` calls after the first frame of a live run loop.
  var appears: Int
  /// The distinct codes of the runtime issues that the run loop reported.
  var issues: [String]

  var description: String {
    "\(realization), rows \(rows), chrome \(chrome), evaluated \(evaluated), "
      + "appears \(appears), issues \(issues)"
  }
}

/// Observes `content` twice in a terminal of `size`: one render pass gives the
/// structure and the number of row closures that a pass evaluates, and the
/// first frame of a live run loop gives the `onAppear` calls and the issues.
@MainActor
func observeRealization<Content: View>(
  _ name: String,
  size: CellSize = .init(width: 30, height: 10),
  @ViewBuilder content: @escaping @MainActor (RealizationLog) -> Content
) throws -> RealizationShape {
  let renderLog = RealizationLog()
  let snapshot = DefaultRenderer().render(
    content(renderLog),
    context: .init(identity: testIdentity("RealizationShape", name)),
    proposal: .init(width: .finite(size.width), height: .finite(size.height)))
  let collection = try #require(
    firstCollectionNode(in: snapshot.resolvedTree), "\(name) resolved no collection")
  var rows = collection.indexedChildSource?.count ?? collection.children.count
  var chrome = 0
  switch collection.drawPayload {
  case .list(let payload):
    rows = payload.virtualRowCount ?? payload.items.count { $0.kind == .row }
    chrome = payload.items.count { $0.kind != .row }
  case .table(let payload):
    rows = payload.rowCount
  default:
    break
  }

  let liveLog = RealizationLog()
  let harness = try SetDLiveHarness("RealizationShape-\(name)", size: size) { content(liveLog) }
  defer { harness.shutdown() }
  return RealizationShape(
    realization: collection.indexedChildSource == nil ? .eager : .indexed,
    rows: rows,
    chrome: chrome,
    evaluated: renderLog.evaluations.count,
    appears: liveLog.appears.count,
    issues: Set(harness.runLoop.reportedRuntimeIssues.map(\.code)).sorted())
}

/// The first `List`, `Table` or `LazyVStack` node of a resolved tree.
private func firstCollectionNode(in root: ResolvedNode) -> ResolvedNode? {
  var work = [root]
  while let node = work.popLast() {
    if node.kind == .view(.list) || node.kind == .view(.table) || node.kind == .view(.lazyVStack) {
      return node
    }
    work.append(contentsOf: node.children.reversed())
  }
  return nil
}

extension List {
  /// The same list on the windowed path.
  ///
  /// Only the data initializers set this package flag today. Stage 2 drops the
  /// flag, so this is how a builder-authored list will resolve after it.
  func forcingIndexedDataSource() -> Self {
    var copy = self
    copy.usesIndexedDataSource = true
    return copy
  }
}

extension Table {
  /// The same table on the windowed path. See `List.forcingIndexedDataSource()`.
  func forcingIndexedDataSource() -> Self {
    var copy = self
    copy.usesIndexedDataSource = true
    return copy
  }
}

/// A row that owns state: a button whose label counts its presses (`c002=1`).
@MainActor
struct RealizationCounterRow: View {
  let index: Int
  @State private var count = 0

  var body: some View {
    Button("\(setDPadded(index, "c"))=\(count)") { count += 1 }
  }
}
