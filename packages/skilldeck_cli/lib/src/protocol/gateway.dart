/// Gateway tools need SkillDeck Cloud sign-in. Turn this on together with the
/// first release that ships Cloud.
const gatewayToolsEnabled = false;

/// Stable gateway messages shared by the Command Host, CLI and local MCP.
const gatewayFailureMessages = <String, String>{
  'signInRequired': 'SkillDeck tools need sign-in. Sign in to SkillDeck, then run the command again.',
  'notAllowed': 'This tool needs SkillDeck Pro.',
  'insufficientCredits': 'Not enough SkillDeck credits. Buy credits at https://skilldeck.cc/pricing.',
  'spendingLimitReached': "Today's SkillDeck spending limit is reached. Change it in your SkillDeck account.",
  'invalidInput': 'The input does not match this tool.',
  'toolNotFound': 'No SkillDeck tool has this name.',
  'rateLimited': 'Too many calls. Wait a minute and try again.',
  'toolUnavailable': 'The tool did not finish. Your credits were returned.',
  'toolFailed':
      'The tool did not finish. Your credits will be returned shortly.',
  'tooManyJobs': 'Too many jobs are running. Wait for one to finish.',
  'jobNotFound': 'No job has this id.',
  'waitTimedOut':
      'The job is still running. Run skilldeck tool job <jobId> later.',
  'gatewayUnavailable': 'Could not reach SkillDeck. Try again later.',
};
