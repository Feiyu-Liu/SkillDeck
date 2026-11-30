// T47-only debug entrypoint. The normal entrypoint never enables this path.
import 'main.dart' as app;

Future<void> main(List<String> args) => app.runSkillDeck(
  args,
  acceptanceRoot: const String.fromEnvironment('SKILLDECK_ACCEPTANCE_ROOT'),
);
