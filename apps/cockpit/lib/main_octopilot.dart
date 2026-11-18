import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ghostwriter/ghostwriter.dart';
import 'package:octo_notes/octo_notes.dart';
import 'package:octo_slides/octo_slides.dart';
import 'package:octopilot_shell/octopilot_shell.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_studio/study_studio.dart';

import 'access/app_access.dart';
import 'access/not_invited_page.dart';
import 'modules/module_auth.dart';
import 'modules/module_push.dart';
import 'modules/study_voice_adapter.dart';
import 'push/announcement_banner.dart';
import 'push/device_registrar.dart';
import 'push/notification_prompt.dart';
import 'voice/pocket_voice_engine.dart';

/// The Octopilot app: the shell (main chat Home, a Library per mode,
/// Settings) with the modules that are out. Signs in with the shared
/// Octopilot Firebase account; without Firebase config it runs as the dev
/// user.
///
///   flutter run -t lib/main_octopilot.dart
/// `--dart-define=OCTOPILOT_DEV_AUTH=true` skips Firebase and runs as the
/// dev user, for a phone against a dev API with auth off.
const _devAuth = bool.fromEnvironment('OCTOPILOT_DEV_AUTH');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!_devAuth) await initStudioFirebase();
  runApp(
    ProviderScope(
      overrides: [
        // OctoNotes signs in with the app's one Firebase account too.
        ...moduleAuthOverrides,
        studyPushProvider.overrideWith(
          (ref) => ref.watch(studyPushImplProvider),
        ),
        // The Deck lists studios from Study Studio's own API, so each opens.
        deckStudiosProvider.overrideWith(
          (ref) => () async => [
            for (final s in await ref.read(studioSummariesProvider.future))
              (id: s.id, title: s.title, subtitle: s.subject.isEmpty ? null : s.subject),
          ],
        ),
      ],
      child: const OctopilotApp(),
    ),
  );
}

const _themeKey = 'octopilot.theme';
const _voiceKey = 'octopilot.voice';

class OctopilotApp extends ConsumerStatefulWidget {
  const OctopilotApp({super.key});

  @override
  ConsumerState<OctopilotApp> createState() => _OctopilotAppState();
}

class _OctopilotAppState extends ConsumerState<OctopilotApp> {
  late final GwAuth _auth = ref.read(ghostWriterAuthProvider);
  late final GhostWriterModule _ghostWriter = GhostWriterModule(
    auth: _auth,
    push: ref.read(ghostWriterPushProvider),
  );
  final _studyStudio = const StudyStudioModule();
  late final _octoSlides = OctoSlidesModule(idToken: _auth.idToken);
  final _account = ValueNotifier<ShellAccount?>(null);
  final _theme = ValueNotifier<ThemeMode>(ThemeMode.system);
  final _voice = ValueNotifier<String>(octopilotVoices.first.id);
  final _voiceEngine = PocketVoiceEngine();
  late final _studyVoice = EngineStudyVoice(_voiceEngine, _voice);
  StreamSubscription<bool>? _signIns;
  late final _access = AppAccessWatcher(idToken: _auth.idToken);

  /// This phone's record on the server, for announcements.
  late final _registrar = DeviceRegistrar(
    idToken: _auth.idToken,
    deviceId: () async =>
        await ref.read(ghostWriterPushProvider)?.deviceId() ?? 'none',
  );

  /// Where to go: tapped notifications, and the in-app banner (Home).
  final _links = StreamController<String>.broadcast();
  StreamSubscription<String>? _pushLinks;

  /// Every module, and the feature flag that hides it.
  late final List<(ShellModuleEntry, String?)> _allModules = [
    (
      ShellModuleEntry(
        id: _ghostWriter.id,
        mode: ShellMode.create,
        title: _ghostWriter.title,
        description: 'Essays with AI, from brief to sources to draft.',
        icon: Icons.history_edu_rounded,
        path: _ghostWriter.rootPath,
      ),
      'ghostwriter',
    ),
    (
      ShellModuleEntry(
        id: _studyStudio.id,
        mode: ShellMode.learn,
        title: 'Study Studio',
        description: 'Flashcards and practice from your material.',
        icon: Icons.style_outlined,
        path: _studyStudio.rootPath,
      ),
      'study_studio',
    ),
    (
      const ShellModuleEntry(
        id: 'octo_notes',
        mode: ShellMode.create,
        title: 'OctoNotes',
        description: 'Notes that organise themselves.',
        icon: Icons.sticky_note_2_outlined,
        path: '/notes',
      ),
      null,
    ),
    (
      ShellModuleEntry(
        id: _octoSlides.id,
        mode: ShellMode.create,
        title: _octoSlides.title,
        description: 'Slide decks designed with AI, ready to present.',
        icon: _octoSlides.icon,
        path: _octoSlides.rootPath,
      ),
      // Off in production until the admin app switches it on.
      'octoslides',
    ),
    // Organize is the Backpack: subjects, chapters and files, the
    // timetable and assignments. It's Organize's only module, so the mode
    // opens it directly.
    (
      const ShellModuleEntry(
        id: 'backpack',
        mode: ShellMode.organize,
        title: 'Backpack',
        description: 'Subjects, chapters and files, your timetable and assignments.',
        icon: Icons.backpack_outlined,
        path: '/backpack',
      ),
      null,
    ),
  ];

  /// The modules shown; the admin app's flags take some away.
  late final List<ShellModuleEntry> _modules = [
    for (final (m, _) in _allModules) m,
  ];

  late final ShellServices _services = ShellServices(
    // Until the app's own API exists, the main chat is answered by
    // GhostWriter's API (Ask Octo, scoped to the whole app).
    chat: LocalMainChat(answer: _answer),
    voice: _voiceEngine,
    voices: octopilotVoices,
    voiceId: _voice,
    onVoiceChanged: _saveVoice,
    modules: _modules,
    account: _account,
    themeMode: _theme,
    setThemeMode: _setTheme,
    onAiSettings: (context) =>
        GhostWriterHost.showAiSettings(context, auth: _auth),
    onNotifications: _soon,
    onCredits: _soon,
    onAbout: _soon,
    onSignIn: _auth.enabled ? _signIn : null,
    onSignOut: _auth.enabled ? _signOut : null,
    // Needs the account-deletion endpoint.
    onDeleteAccount: (context) async => _soon(context),
    // "Open my Krebs cycle notes": a notebook by name, else the notes search.
    findNote: (query) => ref.read(octoNoteFinderProvider)(query),
  );

  @override
  void initState() {
    super.initState();
    _loadTheme();
    // The first greeting, made now: it also loads the on-device model.
    _loadVoice().then((_) => _services.prepareGreeting());
    _signIns = _auth.authStateChanges().listen((_) => _loadAccount());
    _pushLinks = notificationLinks(
      ref.read(ghostWriterPushProvider),
    ).listen(_links.add);
    _access.access.addListener(_onAccess);
    _loadAccount();
  }

  /// Stops this phone's Study Studio notifications while the sign-in still
  /// works, then signs out.
  Future<void> _signOut() async {
    await _registrar.signOut();
    await ref.read(studyPushLinkProvider)?.unregister();
    await _auth.signOut();
  }

  @override
  void dispose() {
    _signIns?.cancel();
    _access.dispose();
    _registrar.dispose();
    _pushLinks?.cancel();
    _links.close();
    _services.conversation.dispose();
    super.dispose();
  }

  Future<void> _loadVoice() async {
    try {
      final saved = (await SharedPreferences.getInstance()).getString(
        _voiceKey,
      );
      if (octopilotVoices.any((v) => v.id == saved)) _voice.value = saved!;
    } on Object {
      // No saved choice: the first voice.
    }
  }

  Future<void> _saveVoice(String id) async {
    try {
      await (await SharedPreferences.getInstance()).setString(_voiceKey, id);
    } on Object {
      // Kept for this session only.
    }
  }

  Future<void> _loadTheme() async {
    try {
      final saved = (await SharedPreferences.getInstance()).getString(
        _themeKey,
      );
      final mode = ThemeMode.values.where((m) => m.name == saved).firstOrNull;
      if (mode != null) _theme.value = mode;
    } on Object {
      // No saved choice: follow the system.
    }
  }

  Future<void> _setTheme(ThemeMode mode) async {
    _theme.value = mode;
    try {
      await (await SharedPreferences.getInstance()).setString(
        _themeKey,
        mode.name,
      );
    } on Object {
      // Kept for this session only.
    }
  }

  /// Bumped on every load; an older load that finishes late is dropped.
  int _accountLoad = 0;

  /// The account: shown at once from the sign-in itself (name, email, Google
  /// photo), then the server adds the plan and the balance. A server that
  /// doesn't answer is asked again; the account stays shown meanwhile.
  Future<void> _loadAccount() async {
    final load = ++_accountLoad;
    if (_auth.enabled && !_auth.isSignedIn) {
      _account.value = null;
      _access.stop();
      return;
    }
    _access.start();
    _registrar.start();
    final profile = ref.read(authServiceProvider).profile;
    if (profile != null) {
      final was = _account.value;
      _account.value = ShellAccount(
        name: profile.name ?? profile.email ?? 'You',
        email: profile.email,
        photoUrl: profile.photoUrl ?? was?.photoUrl,
        plan: was?.plan,
        credits: was?.credits,
      );
    }
    Map<String, dynamic>? me;
    for (var attempt = 0; me == null && attempt < 4; attempt++) {
      try {
        me = await GhostWriterHost.me(auth: _auth);
      } on Object {
        if (load != _accountLoad) return;
        await Future<void>.delayed(Duration(seconds: 1 << attempt));
      }
      if (load != _accountLoad) return;
    }
    if (me == null) return; // the sign-in's profile stays
    // Signed in: this phone gets Study Studio notifications if allowed.
    ref.read(studyPushLinkProvider)?.start();
    _account.value = ShellAccount(
      name: (me['name'] as String?) ?? profile?.name ?? (me['email'] as String?) ?? 'You',
      email: (me['email'] as String?) ?? profile?.email,
      photoUrl: profile?.photoUrl ?? me['photoUrl'] as String?,
      plan: me['plan'] as String?,
      credits: (me['octoCredits'] as num?)?.toInt(),
    );
  }

  /// Settings' "Sign in": the account picker, then the account at once.
  Future<void> _signIn() async {
    await _auth.signIn();
    await _loadAccount();
  }

  /// The admin app changed something: show or hide modules, move the
  /// balance, or (off the test list) shut the app.
  void _onAccess() {
    final access = _access.access.value;
    if (access == null) return;
    final shown = [
      for (final (m, flag) in _allModules)
        if (flag == null || access.on(flag)) m,
    ];
    if (!listEquals(
      shown.map((m) => m.id).toList(),
      _modules.map((m) => m.id).toList(),
    )) {
      _modules
        ..clear()
        ..addAll(shown);
    }
    final account = _account.value;
    if (account != null &&
        access.credits != null &&
        access.credits != account.credits) {
      _account.value = ShellAccount(
        name: account.name,
        email: account.email,
        photoUrl: account.photoUrl,
        plan: account.plan,
        credits: access.credits,
      );
    }
    if (mounted) setState(() {});
  }

  Future<String> _answer(String text, List<ChatMessage> history) =>
      GhostWriterHost.askApp(
        text,
        history: [
          for (final m in history)
            {
              'role': m.role == ChatRole.user ? 'user' : 'assistant',
              'text': m.text,
            },
        ],
        auth: _auth,
      );

  void _soon(BuildContext context) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(const SnackBar(content: Text('Coming soon.')));

  @override
  Widget build(BuildContext context) {
    final access = _access.access.value;
    if (access != null && !access.invited) {
      return NotInvitedApp(
        email: access.email,
        theme: _theme,
        onSignOut: _auth.enabled ? _signOut : null,
      );
    }
    return _shell();
  }

  Widget _shell() => ProviderScope(
    // Study Studio answers out loud and reads questions with the same voice.
    overrides: [studyVoiceProvider.overrideWithValue(_studyVoice)],
    child: OctopilotShellApp(
      services: _services,
      moduleRoutes: [..._ghostWriter.routes(), ..._studyStudio.routes(), ...const OctoNotesModule().routes(), ..._octoSlides.routes()],
      links: _links.stream,
      overlay: (context, child) => NotificationPrompt(
        registrar: _registrar,
        child: AnnouncementBanner(
          announcements: foregroundAnnouncements(),
          onOpen: () => _links.add('/'),
          child: child,
        ),
      ),
    ),
  );
}
