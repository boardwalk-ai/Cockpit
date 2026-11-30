import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ghostwriter/ghostwriter.dart';
import 'package:go_router/go_router.dart';
import 'package:guided_generation/guided_generation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:octo_notes/octo_notes.dart';
import 'package:octo_slides/octo_slides.dart';
import 'package:octopilot_shell/octopilot_shell.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_studio/study_studio.dart';

import 'access/app_access.dart';
import 'access/not_invited_page.dart';
import 'home/today_card.dart';
import 'modules/essays_library_bridge.dart';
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

/// octopilot-rs (shared with OctopilotWeb), for Guided Generation:
/// `--dart-define=GUIDED_API_URL=https://…/api`.
const _guidedApi = String.fromEnvironment('GUIDED_API_URL');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!_devAuth) await initStudioFirebase();
  final lastLocations = await _loadModuleLocations();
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
      child: OctopilotApp(lastLocations: lastLocations),
    ),
  );
}

const _placesKey = 'octopilot.places';

/// Pages that only make sense while they're happening (a live lecture, an
/// upload, a build, a link just opened): a module coming back to one of
/// these opens at its start instead.
const _passingPages = [
  '/notes/session', '/notes/record', '/notes/join', '/notes/finalize',
  '/study/upload', '/study/build/', '/study/share/', '/s/',
];

/// Where each module was left (module id → location), saved as the user
/// moves, so a module opens there again after the app is closed.
Future<Map<String, String>> _loadModuleLocations() async {
  try {
    final raw = (await SharedPreferences.getInstance()).getString(_placesKey);
    if (raw == null) return const {};
    return {
      for (final e in (jsonDecode(raw) as Map<String, dynamic>).entries)
        if (e.value is String && !_passingPages.any((e.value as String).startsWith)) e.key: e.value as String,
    };
  } on Object {
    return const {};
  }
}

const _themeKey = 'octopilot.theme';
const _voiceKey = 'octopilot.voice';
const _chatKey = 'octopilot.chat';

class OctopilotApp extends ConsumerStatefulWidget {
  const OctopilotApp({super.key, this.lastLocations = const {}});

  /// Where each module was left last time.
  final Map<String, String> lastLocations;

  @override
  ConsumerState<OctopilotApp> createState() => _OctopilotAppState();
}

class _OctopilotAppState extends ConsumerState<OctopilotApp> {
  late final GwAuth _auth = ref.read(ghostWriterAuthProvider);
  late final GhostWriterModule _ghostWriter = GhostWriterModule(
    auth: _auth,
    push: ref.read(ghostWriterPushProvider),
    // The open essay is held in the Library while Essays has it.
    wrap: (context, build) => EssaysLibraryLink(build: build),
  );

  /// Essays' projects on the Library shelf.
  late final _essaysBridge = GhostWriterEssaysBridge(_auth);
  final _studyStudio = const StudyStudioModule();
  late final _octoSlides = OctoSlidesModule(
    idToken: _auth.idToken,
    guidedApiBase: _guidedApi,
    chrome: SlidesChrome(
      menu: (_) => const ShellDrawer(),
      credits: _slidesCredits,
      account: (context) => ValueListenableBuilder(
        valueListenable: _account,
        builder: (context, account, _) => IconButton(
          tooltip: 'Settings',
          onPressed: () {
            HapticFeedback.selectionClick();
            context.push('/settings');
          },
          icon: ShellAvatar(account: account),
        ),
      ),
    ),
  );

  /// OctoCredits as Slides' header shows them.
  late final _slidesCredits = ValueNotifier<int?>(null);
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
        icon: Icons.history_edu_outlined,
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
        // A shared studio's link opens in Study Studio's tab.
        alsoPaths: const ['/s'],
      ),
      'study_studio',
    ),
    (
      const ShellModuleEntry(
        id: LibraryModule.id,
        mode: ShellMode.create,
        title: LibraryModule.title,
        description: 'Every essay you write, finished or not.',
        icon: Icons.auto_stories_outlined,
        path: LibraryModule.rootPath,
      ),
      null,
    ),
    (
      const ShellModuleEntry(
        id: GuidedGenerationModule.id,
        mode: ShellMode.create,
        title: GuidedGenerationModule.title,
        description: 'An essay with AI, one step at a time.',
        icon: Icons.edit_note_outlined,
        path: GuidedGenerationModule.rootPath,
      ),
      null,
    ),
    (
      const ShellModuleEntry(
        id: 'octo_notes',
        mode: ShellMode.create,
        title: 'Notes',
        description: 'Notes that organise themselves.',
        icon: Icons.sticky_note_2_outlined,
        path: '/notes',
        // The Deck is OctoNotes' page too.
        alsoPaths: ['/deck'],
      ),
      null,
    ),
    (
      ShellModuleEntry(
        id: _octoSlides.id,
        mode: ShellMode.create,
        title: _octoSlides.title,
        description: 'Slide decks designed with AI, ready to present.',
        icon: Icons.slideshow_outlined,
        path: _octoSlides.rootPath,
      ),
      // Off in production until the admin app switches it on.
      'octoslides',
    ),
    // Organize is the Study Planner & Time Table ("backpack" in code): subjects, chapters and files, the
    // timetable and assignments. It's Organize's only module, so the mode
    // opens it directly.
    (
      const ShellModuleEntry(
        id: 'backpack',
        mode: ShellMode.organize,
        title: 'Study Planner & Time Table',
        description: 'Subjects, chapters and files, your time table and assignments.',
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
    onChatPrefChanged: _saveChatPref,
    pickImage: _pickImage,
    homeCard: (context) => TodayCard(
      onOpen: () {
        final backpack = _modules.where((m) => m.id == 'backpack').firstOrNull;
        if (backpack != null) _services.openModule(context, backpack);
      },
    ),
  );

  @override
  void initState() {
    super.initState();
    _loadTheme();
    _loadChatPrefs();
    _account.addListener(_syncGuidedAccount);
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
    _placesSave?.cancel();
    _access.dispose();
    _registrar.dispose();
    _pushLinks?.cancel();
    _links.close();
    _services.conversation.dispose();
    _account.removeListener(_syncGuidedAccount);
    _guidedAccount.dispose();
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

  Future<String> _answer(String text, List<ChatMessage> history, ChatAsk ask) {
    final image = ask.image;
    return GhostWriterHost.askApp(
      text,
      history: [
        for (final m in history)
          {
            'role': m.role == ChatRole.user ? 'user' : 'assistant',
            'text': m.text,
          },
      ],
      auth: _auth,
      model: ask.model,
      effort: ask.effort,
      web: ask.web,
      image: image == null
          ? null
          : {'mime': image.mime, 'data': base64Encode(image.bytes)},
    );
  }

  /// A photo for the chat, from the gallery or the camera; shrunk so it
  /// stays under the server's 1.5 MB.
  Future<ChatImage?> _pickImage(BuildContext context) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take a photo'),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose from gallery'),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null) return null;
    for (final (side, quality) in const [(1600.0, 80), (1100.0, 65), (800.0, 55)]) {
      final file = await ImagePicker().pickImage(
        source: source,
        maxWidth: side,
        maxHeight: side,
        imageQuality: quality,
      );
      if (file == null) return null;
      final bytes = await file.readAsBytes();
      // base64 grows by a third; the server takes 1.5 MB of it.
      if (bytes.length * 4 / 3 <= 1450000) {
        return ChatImage(bytes: bytes, mime: _mimeOf(file));
      }
      // Too big: picking again from the camera would ask for a new shot.
      if (source == ImageSource.camera) break;
    }
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('That photo is too large. Try another.')),
      );
    }
    return null;
  }

  static String _mimeOf(XFile file) {
    final type = file.mimeType;
    if (type != null && type.startsWith('image/')) return type;
    final name = file.name.toLowerCase();
    if (name.endsWith('.png')) return 'image/png';
    if (name.endsWith('.webp')) return 'image/webp';
    return 'image/jpeg';
  }

  Future<void> _loadChatPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final model = prefs.getString('$_chatKey.model');
      if (chatModels.any((m) => m.id == model)) {
        _services.chatModel.value = model!;
      }
      final effort = prefs.getString('$_chatKey.effort');
      if (chatEfforts.contains(effort)) _services.chatEffort.value = effort!;
      final background = prefs.getString('$_chatKey.background');
      if (background != null) _services.chatBackground.value = background;
    } on Object {
      // No saved choices: the defaults.
    }
  }

  late final _places = Map<String, String>.of(widget.lastLocations);
  Timer? _placesSave;

  /// Remembers where the user is in a module (written a moment later, once
  /// they've stopped moving).
  void _rememberPlace(String moduleId, String location) {
    _places[moduleId] = location;
    _placesSave?.cancel();
    _placesSave = Timer(const Duration(milliseconds: 800), () async {
      try {
        await (await SharedPreferences.getInstance()).setString(_placesKey, jsonEncode(_places));
      } on Object {
        // Remembered for this session only.
      }
    });
  }

  Future<void> _saveChatPref(String key, String value) async {
    try {
      await (await SharedPreferences.getInstance()).setString('$_chatKey.$key', value);
    } on Object {
      // Kept for this session only.
    }
  }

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

  /// The account as Guided Generation shows it.
  late final _guidedAccount = ValueNotifier<GuidedAccount?>(null);
  late final _guidedHost = GuidedHost(
    apiBase: _guidedApi,
    idToken: _auth.idToken,
    account: _guidedAccount,
    menu: (_) => const ShellDrawer(),
  );

  void _syncGuidedAccount() {
    final a = _account.value;
    _guidedAccount.value = a == null ? null : GuidedAccount(name: a.name, credits: a.credits, plan: a.plan);
    _slidesCredits.value = a?.credits;
  }

  Widget _shell() => ProviderScope(
    overrides: [
      // Study Studio answers out loud and reads questions with the same voice.
      studyVoiceProvider.overrideWithValue(_studyVoice),
      guidedHostProvider.overrideWithValue(_guidedHost),
      essaysBridgeProvider.overrideWithValue(_essaysBridge),
    ],
    child: OctopilotShellApp(
      services: _services,
      lastLocations: widget.lastLocations,
      onModuleLocation: _rememberPlace,
      moduleRoutes: [
        ..._ghostWriter.routes(),
        ..._studyStudio.routes(),
        ...const OctoNotesModule().routes(),
        ..._octoSlides.routes(),
        ...const GuidedGenerationModule().routes(),
        ...const LibraryModule().routes(),
      ],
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
