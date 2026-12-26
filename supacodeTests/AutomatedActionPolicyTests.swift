import Testing

@testable import SupacodeSettingsShared
@testable import supacode

struct AutomatedActionPolicyTests {
  @Test func onlyCommandsCanSkipTheQuestion() {
    #expect(AutomatedActionPolicy.cliOnly.allowsBypass(from: .socket))
    #expect(!AutomatedActionPolicy.never.allowsBypass(from: .socket))
  }

  @Test(arguments: AutomatedActionPolicy.allCases) func linksAlwaysAsk(_ policy: AutomatedActionPolicy) {
    #expect(!policy.allowsBypass(from: .urlScheme))
  }
}
