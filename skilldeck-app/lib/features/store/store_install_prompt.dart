final _officialHost = RegExp(
  r'^(?:[a-z][a-z0-9+.-]*:)?//(?:[^/?#]*@)?skilldeck\.cc(?=[:/?#]|$)',
  caseSensitive: false,
);
final _slug = RegExp(r'^[a-z][a-z0-9-]{2,63}$');
final _locator = RegExp(
  r'^https://skilldeck\.cc/skills/([a-z][a-z0-9-]{2,63})/?$',
);

String storeInstallUrl(String slug) {
  if (_slug.firstMatch(slug)?.end != slug.length) {
    throw const FormatException('Invalid Store slug');
  }
  return 'https://skilldeck.cc/skills/$slug';
}

/// Returns null for ordinary sources. Rejects malformed URLs on the Store
/// host before the generic source parser can pass them to Git.
String? parseStoreInstallLocator(String input) {
  if (Uri.tryParse(input)?.host.toLowerCase() != 'skilldeck.cc' &&
      !_officialHost.hasMatch(input)) {
    return null;
  }
  final match = _locator.firstMatch(input);
  if (match == null || match.end != input.length) {
    throw const FormatException('Invalid Store locator');
  }
  return match[1]!;
}

String storeInstallPrompt({
  required String title,
  required String slug,
  required String locale,
}) {
  final url = storeInstallUrl(slug);
  final command = 'skilldeck install $url --agent <agent id>';
  return locale == 'zh'
      ? '请把 SkillDeck 的 Skill“$title”添加给你自己。运行下面的命令，把\n'
            '<agent id> 换成你自己的 Agent ID（Claude Code 用 claude-code，Codex\n'
            '用 codex）：\n\n'
            '$command\n\n'
            '如果找不到 skilldeck 命令，请先停下，提醒我从\n'
            'https://skilldeck.cc/download 安装 SkillDeck。'
      : 'Add the SkillDeck Skill "$title" for yourself. Run this command, with\n'
            'your own Agent id in place of <agent id> (claude-code for Claude Code,\n'
            'codex for Codex):\n\n'
            '$command\n\n'
            'If the skilldeck command is not found, stop and tell me to install\n'
            'SkillDeck from https://skilldeck.cc/download first.';
}
