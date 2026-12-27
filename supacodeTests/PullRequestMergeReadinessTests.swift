import Foundation
import SupacodeSettingsShared
import Testing

@testable import supacode

@MainActor
struct PullRequestMergeReadinessTests {
  @Test func mergeReadinessUsesConflictReasonFirst() {
    let pullRequest = makePullRequest(
      reviewDecision: "CHANGES_REQUESTED",
      mergeable: "CONFLICTING",
      mergeStateStatus: "DIRTY"
    )

    let readiness = PullRequestMergeReadiness(pullRequest: pullRequest)

    #expect(readiness.blockingReason == .mergeConflicts)
    #expect(readiness.label == "Conflicts with the base branch")
    #expect(readiness.isConflicting)
  }

  @Test func mergeReadinessUsesChangesRequestedWhenNoConflict() {
    let pullRequest = makePullRequest(
      reviewDecision: "CHANGES_REQUESTED",
      mergeable: "MERGEABLE",
      mergeStateStatus: "CLEAN"
    )

    let readiness = PullRequestMergeReadiness(pullRequest: pullRequest)

    #expect(readiness.blockingReason == .changesRequested)
    #expect(readiness.label == "A reviewer asked for changes")
  }

  @Test func mergeReadinessUsesFailedChecksCountWhenPresent() {
    let pullRequest = makePullRequest(
      mergeable: "MERGEABLE",
      mergeStateStatus: "CLEAN",
      checks: [
        ForgePullRequestStatusCheck(status: "COMPLETED", conclusion: "FAILURE", state: nil),
        ForgePullRequestStatusCheck(status: "COMPLETED", conclusion: "FAILURE", state: nil),
      ]
    )

    let readiness = PullRequestMergeReadiness(pullRequest: pullRequest)

    #expect(readiness.blockingReason == .checksFailed(2))
    #expect(readiness.label == "2 checks failed")
  }

  @Test func mergeReadinessIsMergeableWhenMergeable() {
    let pullRequest = makePullRequest(
      mergeable: "MERGEABLE",
      mergeStateStatus: "BEHIND"
    )

    let readiness = PullRequestMergeReadiness(pullRequest: pullRequest)

    #expect(readiness.blockingReason == nil)
    #expect(readiness.assessment == .mergeable)
    #expect(readiness.label == "Mergeable")
  }

  @Test func mergeReadinessIsCheckingWhileMergeabilityIsUnknown() {
    let pullRequest = makePullRequest(
      mergeable: "UNKNOWN",
      mergeStateStatus: "BEHIND"
    )

    let readiness = PullRequestMergeReadiness(pullRequest: pullRequest)

    #expect(readiness.assessment == .checking)
    #expect(readiness.blockingReason == nil)
    #expect(readiness.label == "Checking")
  }

  @Test func mergeReadinessIsCheckingWhenMergeabilityIsMissing() {
    let pullRequest = makePullRequest(
      mergeable: nil,
      mergeStateStatus: nil
    )

    let readiness = PullRequestMergeReadiness(pullRequest: pullRequest)

    #expect(readiness.assessment == .checking)
  }

  @Test func twoReasons() {
    let pullRequest = makePullRequest(
      reviewDecision: "CHANGES_REQUESTED", mergeable: "MERGEABLE", checks: checks(failed: 1, passed: 3))

    #expect(PullRequestMergeReadiness(pullRequest: pullRequest).reasons == [.checksFailed(1), .changesRequested])
    let verdict = PullRequestVerdict(pullRequest: pullRequest, now: now)
    #expect(verdict.title == "Cannot be merged yet")
    #expect(verdict.lines.map(\.text) == ["1 check failed", "A reviewer asked for changes"])
    #expect(!verdict.canMerge)
  }

  @Test func readySaysHowManyChecksPassed() {
    let verdict = PullRequestVerdict(
      pullRequest: makePullRequest(mergeable: "MERGEABLE", checks: checks(passed: 41)), now: now)

    #expect(verdict.title == "Ready to merge")
    #expect(verdict.lines == [.init(mark: .icon(.check), text: "41 checks passed")])
    #expect(verdict.canMerge)
  }

  @Test func whatTheForgeHoldsBackIsNotCalledReady() {
    let verdict = PullRequestVerdict(
      pullRequest: makePullRequest(
        reviewDecision: "REVIEW_REQUIRED", mergeable: "MERGEABLE", mergeStateStatus: "BLOCKED"),
      now: now)

    #expect(verdict.title == "Not ready to merge yet")
    #expect(verdict.lines.map(\.text) == ["Waiting for a review"])
    #expect(verdict.canMerge)
  }

  @Test func draftNamesWhatStillRuns() {
    let verdict = PullRequestVerdict(
      pullRequest: makePullRequest(
        mergeable: "MERGEABLE", checks: checks(running: 3, passed: 2), isDraft: true, forgeBlockedReason: "Draft"),
      now: now)

    #expect(verdict.title == "Still a draft")
    #expect(verdict.lines == [.init(mark: .status(.working), text: "3 checks running")])
    #expect(!verdict.canMerge)
  }

  @Test(arguments: [
    (3, 720, "QUEUED", "Third in the queue", ["About 12 minutes left"]),
    (12, 20, "AWAITING_CHECKS", "Number 12 in the queue", ["Less than a minute left"]),
    (1, 3600, "QUEUED", "First in the queue", ["About 1 hour left"]),
    (2, 3600, "UNMERGEABLE", "Cannot merge from queue", []),
  ])
  func queuedNamesItsPlace(position: Int, seconds: Int?, state: String, title: String, lines: [String]) {
    let entry = ForgeMergeQueueEntry(position: position, estimatedTimeToMerge: seconds, state: state)
    let verdict = PullRequestVerdict(
      pullRequest: makePullRequest(mergeable: "MERGEABLE", mergeQueueEntry: entry), now: now)

    #expect(verdict.title == title)
    #expect(verdict.lines.map(\.text) == lines)
    #expect(!verdict.canMerge)
  }

  @Test(
    arguments: [
      (7 * 86_400 + 60, "Merged 7 days ago"), (86_400, "Merged 1 day ago"), (7200, "Merged 2h ago"),
      (5, "Merged just now"),
    ] as [(Int, String)])
  func mergedSaysWhen(seconds: Int, title: String) {
    let verdict = PullRequestVerdict(
      pullRequest: makePullRequest(state: .merged, mergedAt: now.addingTimeInterval(-Double(seconds))), now: now)

    #expect(verdict.title == title)
    #expect(verdict.lines.map(\.text) == ["The worktree is still here."])
  }

  @Test func emptyPageSaysWhyThereIsNothing() {
    let twoHoursAgo = now.addingTimeInterval(-7200)
    func page(_ outcome: PullRequestLookup.Outcome?, isChecking: Bool = false) -> PullRequestEmptyPage {
      PullRequestEmptyPage(
        isChecking: isChecking, lookup: outcome.map { PullRequestLookup(outcome: $0, succeededAt: twoHoursAgo) },
        now: now)
    }

    #expect(page(nil, isChecking: true).title == "Checking for a pull request")
    #expect(page(nil).text == "Not checked yet.")
    #expect(page(.loaded).text == "This branch has none yet.")
    // A look in the background changes nothing on the page.
    #expect(page(.loaded, isChecking: true) == page(.loaded))
    let signedOut = page(.signedOut)
    #expect(signedOut.title == "Could not load the pull request")
    #expect(signedOut.text == "You are signed out of the code host. Last checked 2h ago.")
    #expect(signedOut.actions == [.signIn, .tryAgain])
    #expect(page(.turnedOff).actions == [.repositorySettings])
    #expect(PullRequestEmptyPage(isRemote: true, lookup: nil, now: now).actions.isEmpty)
    #expect(PullRequestEmptyPage(isDisabled: true, lookup: nil, now: now).actions == [.settings])
  }

  @Test func runIDComesFromTheChecksOwnLink() throws {
    let github = try makePullRequest().project
    let gitlab = ForgeProjectRef(forgeID: .gitlab, host: "gitlab.com", pathSegments: ["group", "sub", "proj"])
    func runID(_ link: String, _ project: ForgeProjectRef) -> Int? {
      ForgeDispatch.runID(ofCheckAt: link, project: project)
    }
    #expect(runID("https://github.com/acme/atlas-web/actions/runs/123/job/456", github) == 123)
    #expect(runID("https://gitlab.com/group/sub/proj/-/pipelines/777", gitlab) == 777)
    #expect(runID("https://github.com/other/repo/actions/runs/123", github) == nil)
    #expect(runID("https://ci.example.com/pipelines/9", github) == nil)
  }

  @Test func signedOutIsToldFromOtherFailures() {
    let signedOut = "To get started with GitHub CLI, please run:  gh auth login"
    #expect(PullRequestLookup.Outcome(GithubCLIError.commandFailed(signedOut)) == .signedOut)
    #expect(PullRequestLookup.Outcome(GitLabCLIError.commandFailed("401 Unauthorized")) == .signedOut)
    // Said on one stream, while the other has something else.
    let mixed = "glab: request failed\n{\"message\":\"401 Unauthorized\"}"
    #expect(
      PullRequestLookup.Outcome(GitLabCLIError.commandFailed("glab: request failed", allOutput: mixed)) == .signedOut)
    #expect(
      PullRequestLookup.Outcome(GithubCLIError.commandFailed("gh: request failed", allOutput: mixed)) == .signedOut)
    #expect(PullRequestLookup.Outcome(GithubCLIError.unavailable) == .noTool)
    let raw = PullRequestLookup.Outcome(GithubCLIError.commandFailed("Command failed: gh api graphql -f query=…"))
    #expect(raw == .failed("The code host did not give a usable answer."))
  }

  @Test func mergeAnywayNamesRunningChecks() {
    let question = question(.merge, checks: checks(running: 1, passed: 40))

    #expect(question.title == "Merge pull request #1 into main?")
    #expect(question.checks == "1 still running, 40 passed")
    #expect(question.checksStatus == .working)
    #expect(question.text == "One check has not finished. This cannot be undone from Supacode.")
    #expect(question.confirmTitle == "Merge Anyway")
    #expect(question.isUnfinished)
  }

  @Test func mergeWithEverythingPassedAnswersToReturn() {
    let question = question(.merge, checks: checks(passed: 41))

    #expect(question.checks == "41 passed")
    #expect(question.checksStatus == nil)
    #expect(question.text == "This cannot be undone from Supacode.")
    #expect(question.confirmTitle == "Merge #1")
    #expect(!question.isUnfinished)
    #expect(question.methodTitle == "Merge commit")
  }

  @Test func closeTextKeepsBranch() {
    let question = question(.close)

    #expect(question.title == "Close pull request #1 without merging?")
    #expect(
      question.text
        == "“PR” in acme/atlas-web. Its branch and worktree stay, and it can be opened again in the browser.")
    #expect(question.confirmTitle == "Close #1")
  }

  @Test func gitLabQuestionUsesItsOwnWords() {
    let question = question(.merge, capabilities: .gitlab)

    #expect(question.title == "Merge merge request #1 into main?")
    #expect(question.methodTitle == "As set in the project")
  }

  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  private func question(
    _ kind: PullRequestQuestionFeature.State.Kind, checks: [ForgePullRequestStatusCheck] = [],
    capabilities: ForgeCapabilities = .github
  ) -> PullRequestQuestionFeature.State {
    PullRequestQuestionFeature.State(
      kind: kind, worktreeID: "/tmp/repo/feature", repositoryID: "/tmp/repo", branch: "feature",
      pullRequest: makePullRequest(checks: checks),
      method: .merge, capabilities: capabilities)
  }

  private func checks(failed: Int = 0, running: Int = 0, passed: Int = 0) -> [ForgePullRequestStatusCheck] {
    Array(repeating: ForgePullRequestStatusCheck(status: "COMPLETED", conclusion: "FAILURE"), count: failed)
      + Array(repeating: ForgePullRequestStatusCheck(status: "IN_PROGRESS"), count: running)
      + Array(repeating: ForgePullRequestStatusCheck(status: "COMPLETED", conclusion: "SUCCESS"), count: passed)
  }
}

private func makePullRequest(
  reviewDecision: String? = nil,
  mergeable: String? = nil,
  mergeStateStatus: String? = nil,
  checks: [ForgePullRequestStatusCheck] = [],
  mergeQueueEntry: ForgeMergeQueueEntry? = nil,
  state: PullRequestState = .open,
  isDraft: Bool = false,
  mergedAt: Date? = nil,
  forgeBlockedReason: String? = nil
) -> ForgePullRequest {
  ForgePullRequest(
    number: 1,
    title: "PR",
    state: state,
    additions: 0,
    deletions: 0,
    isDraft: isDraft,
    reviewDecision: reviewDecision,
    mergeable: mergeable,
    mergeStateStatus: mergeStateStatus,
    updatedAt: nil,
    mergedAt: mergedAt,
    url: "https://github.com/acme/atlas-web/pull/1",
    headRefName: "feature",
    baseRefName: "main",
    commitsCount: 1,
    authorLogin: "khoi",
    statusCheckRollup: checks.isEmpty ? nil : ForgePullRequestStatusCheckRollup(checks: checks),
    mergeQueueEntry: mergeQueueEntry,
    forgeBlockedReason: forgeBlockedReason
  )
}
