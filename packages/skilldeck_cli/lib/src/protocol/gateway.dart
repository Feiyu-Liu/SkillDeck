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
  'gatewayUnavailable': 'Could not reach SkillDeck. Try again later.',
};
