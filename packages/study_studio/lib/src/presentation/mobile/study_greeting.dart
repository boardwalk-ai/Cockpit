import 'dart:math' as math;



/// Study-minded greetings: a few for any time and a few for the time of
/// day. `{name}` is the user's first name; lines with it are skipped when
/// the name is not known.
abstract final class StudyGreetings {
  static const anytime = [
    'Welcome back, {name}',
    'Hey {name}, ready to learn?',
    'Let’s make it stick',
  ];

  static const morning = [
    'Good morning, {name}',
    'Morning, {name}. Fresh mind, fresh notes',
    'One topic before coffee?',
  ];

  static const afternoon = [
    'Good afternoon, {name}',
    'Hey {name}, time for a quick review?',
    'A little practice goes a long way',
  ];

  static const evening = [
    'Good evening, {name}',
    'Evening, {name}. Wind down with a review?',
  ];

  static const lateNight = [
    'Hey night owl',
    'Still up, {name}? Short sessions stick best',
    'Burning the midnight oil, {name}?',
  ];

  static List<String> forTime(DateTime time) => switch (time.hour) {
    >= 5 && < 12 => morning,
    >= 12 && < 17 => afternoon,
    >= 17 && < 22 => evening,
    _ => lateNight,
  };

  /// The lines that fit [time] and [name].
  static List<String> choices(DateTime time, String? name) {
    final first = name?.trim().split(RegExp(r'\s+')).first ?? '';
    final known = first.isNotEmpty && first != 'Guest';
    return [
      for (final line in [...forTime(time), ...anytime])
        if (known)
          line.replaceAll('{name}', first)
        else if (!line.contains('{name}'))
          line,
    ];
  }

  /// One line, picked by [seed] (the same all session, so the greeting
  /// does not change under the user on every rebuild).
  static String pick(DateTime time, String? name, {int seed = 0}) {
    final lines = choices(time, name);
    return lines[math.Random(seed).nextInt(lines.length)];
  }

  /// Fixed for the life of the app.
  static final sessionSeed = DateTime.now().millisecondsSinceEpoch;
}
