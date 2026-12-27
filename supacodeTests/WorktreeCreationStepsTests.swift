import Foundation
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct WorktreeCreationStepsTests {
  private func date(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

  private func pending(
    _ stages: KeyValuePairs<WorktreeCreationStage, TimeInterval>, copying: Int? = nil
  ) -> PendingWorktree {
    var pending = PendingWorktree(
      id: WorktreeID("pending:1"), repositoryID: RepositoryID("/tmp/repo"),
      progress: WorktreeCreationProgress(stage: .loadingLocalBranches, worktreeName: "owl"))
    for (stage, seconds) in stages {
      pending.progress.stage = stage
      pending.stepStarts.record(WorktreeCreationStep(stage), at: date(seconds))
    }
    pending.progress.untrackedFilesToCopyCount = copying
    return pending
  }

  @Test func showsWhatIsDoneAndHowLongItTook() {
    let steps = WorktreeCreationSteps(
      pending([.loadingLocalBranches: 10, .resolvingBaseReference: 12, .creatingWorktree: 15], copying: 4))

    // Nothing was fetched, so that is not a step.
    #expect(steps.items.map(\.step) == [.prepare, .create, .open])
    #expect(steps.items.map(\.state) == [.done, .current, .next])
    #expect(steps.items[0].start == date(10))
    #expect(steps.items[0].end == date(15))
    #expect(steps.items[1].end == nil)
    #expect(steps.items[2].start == nil)
    #expect(steps.position == "Step 2 of 3")
    #expect(steps.currentTitle == "Create the worktree and copy 4 files")
    #expect(steps.start == date(10))
  }

  @Test func fetchIsAStepOnceItBegins() {
    var pending = pending([.loadingLocalBranches: 10, .fetchingOrigin: 12])
    pending.progress.fetchRemoteName = "upstream"
    let steps = WorktreeCreationSteps(pending)
    #expect(steps.position == "Step 2 of 4")
    #expect(steps.currentTitle == "Fetch from upstream")
  }

  @Test func theClockStopsWhenItFailed() {
    var pending = pending([.loadingLocalBranches: 10, .creatingWorktree: 12])
    pending.failure = RowFailure(title: "boom", since: date(20))
    let steps = WorktreeCreationSteps(pending)
    #expect(steps.end == date(20))
    #expect(steps.items[1].end == date(20))
  }

  @Test func durations() {
    #expect(WorktreeCreationSteps.clock(48) == "0:48")
    #expect(WorktreeCreationSteps.clock(605) == "10:05")
    #expect(WorktreeCreationSteps.duration(47) == "47s")
    #expect(WorktreeCreationSteps.duration(125) == "2m 5s")
    #expect(WorktreeCreationSteps.duration(-1) == "0s")
  }
}
