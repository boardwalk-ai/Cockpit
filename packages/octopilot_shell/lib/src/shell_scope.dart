import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'chat/chat_controller.dart';
import 'chat/chat_models.dart';
import 'chat/main_chat.dart';
import 'chat/places.dart';
import 'shell_models.dart';
import 'voice/greetings.dart';
import 'voice/voice_engine.dart';

/// Everything the shell needs from the host app. The shell owns the screens;
/// the host owns sign-in, the account, settings that touch a server, and the
/// modules.
class ShellServices {
  ShellServices({
    required this.chat,
    VoiceEngine? voice,
    this.voices = const [],
    ValueNotifier<String>? voiceId,
    this.onVoiceChanged,
    required this.modules,
    required this.account,
    required this.themeMode,
    required this.setThemeMode,
    this.onAiSettings,
    this.onNotifications,
    this.onCredits,
    this.onAbout,
    this.onSignIn,
    this.onSignOut,
    this.onDeleteAccount,
    this.customOpenModule,
    Greeter? greeter,
    this.findNote,
    ValueNotifier<String>? chatModel,
    ValueNotifier<String>? chatEffort,
    ValueNotifier<String>? chatBackground,
    this.onChatPrefChanged,
    this.pickImage,
    this.homeCard,
  }) : chatModel = chatModel ?? ValueNotifier(defaultChatModel),
       chatEffort = chatEffort ?? ValueNotifier('medium'),
       // Plain: the chat is what's read; the others are a choice in Settings.
       chatBackground = chatBackground ?? ValueNotifier('plain'),
       voice = voice ?? DemoVoiceEngine(),
       greeter = greeter ?? Greeter(),
       voiceId =
           voiceId ?? ValueNotifier(voices.isEmpty ? '' : voices.first.id);

  final MainChat chat;

  /// Microphone and speaker for voice chat.
  final VoiceEngine voice;

  /// The voices the user picks from; each has its own orb colours.
  final List<ShellVoice> voices;

  /// The chosen voice's id.
  final ValueNotifier<String> voiceId;

  /// Told when the user picks a voice (to remember it).
  final void Function(String id)? onVoiceChanged;

  /// The chosen voice, or null when there are none.
  ShellVoice? get currentVoice {
    for (final v in voices) {
      if (v.id == voiceId.value) return v;
    }
    return voices.isEmpty ? null : voices.first;
  }

  void setVoice(String id) {
    voiceId.value = id;
    onVoiceChanged?.call(id);
    prepareGreeting();
  }

  /// Picks what voice mode says on opening.
  final Greeter greeter;

  /// The signed-in user's first name, for greetings.
  String? get firstName {
    final name = account.value?.name.trim() ?? '';
    return name.isEmpty ? null : name.split(RegExp(r'\s+')).first;
  }

  /// Voices the next greeting ahead of time (at start, on a voice change,
  /// after voice mode closes), so voice mode opens speaking.
  Future<void> prepareGreeting() {
    final current = currentVoice;
    if (current == null) return Future.value();
    return greeter.prepare(voice, current.id, name: firstName);
  }

  /// The greeting to say now.
  String takeGreeting() => greeter.take(name: firstName);

  /// Every module, out or not, in Library order.
  final List<ShellModuleEntry> modules;

  /// Null while signed out or loading.
  final ValueNotifier<ShellAccount?> account;

  final ValueNotifier<ThemeMode> themeMode;
  final void Function(ThemeMode mode) setThemeMode;

  /// Settings rows; a null one is not shown.
  final void Function(BuildContext context)? onAiSettings;
  final void Function(BuildContext context)? onNotifications;
  final void Function(BuildContext context)? onCredits;
  final void Function(BuildContext context)? onAbout;

  /// Shown while signed out.
  final Future<void> Function()? onSignIn;
  final Future<void> Function()? onSignOut;

  /// Deletes the account for good (after the shell has asked).
  final Future<void> Function(BuildContext context)? onDeleteAccount;

  /// How the host opens a module instead (null: switch tabs).
  final void Function(BuildContext context, ShellModuleEntry module)? customOpenModule;

  /// Opens [module]: switches to its tab, where it is as the user left it.
  /// (A host may open modules its own way instead.)
  void openModule(BuildContext context, ShellModuleEntry module) {
    final custom = customOpenModule;
    if (custom != null) return custom(context, module);
    final tab = _tabIds.indexOf(module.id);
    final tabs = _tabs;
    if (tabs != null && tab >= 0) {
      tabs.goBranch(tab);
    } else {
      context.push(module.path!);
    }
  }

  /// Opens [path] from anywhere. In the current module it's pushed on top;
  /// in another module that module's tab shows it (so it isn't stacked on
  /// the wrong tab).
  void openPath(BuildContext context, String path) {
    final owner = moduleFor(path);
    if (owner?.id == currentModule.value) {
      context.push(path);
    } else {
      context.go(path);
    }
  }

  /// The module whose page [location] is, or null (Home, Settings).
  ShellModuleEntry? moduleFor(String location) {
    final path = Uri.parse(location).path;
    for (final m in modules) {
      if (m.owns(path)) return m;
    }
    return null;
  }

  /// The module on screen (its id), or null on Home.
  final ValueNotifier<String?> currentModule = ValueNotifier(null);

  StatefulNavigationShell? _tabs;
  List<String?> _tabIds = const [];

  /// Called by the app's frame: the tabs, and which module each holds
  /// (null = Home).
  void attachTabs(StatefulNavigationShell tabs, List<String?> ids) {
    _tabs = tabs;
    _tabIds = ids;
  }

  /// Finds the note "open my … notes" asks for: where to open it, or null
  /// when nothing matches. Null when the host can't search notes.
  final Future<String?> Function(String query)? findNote;

  /// The main chat's model (an id from [chatModels]) and thinking level.
  final ValueNotifier<String> chatModel;
  final ValueNotifier<String> chatEffort;

  /// Search the web for the next message only (off again after sending).
  final ValueNotifier<bool> chatWeb = ValueNotifier(false);

  /// The chat's background: an id from `chatBackgrounds`.
  final ValueNotifier<String> chatBackground;

  /// Told when the model, thinking level or background changes (`model`,
  /// `effort`, `background`), to remember it.
  final void Function(String key, String value)? onChatPrefChanged;

  void setChatPref(String key, String value) {
    switch (key) {
      case 'model':
        chatModel.value = value;
      case 'effort':
        chatEffort.value = value;
      case 'background':
        chatBackground.value = value;
    }
    onChatPrefChanged?.call(key, value);
  }

  /// A photo for the next message (the gallery or the camera); null hides
  /// the + button.
  final Future<ChatImage?> Function(BuildContext context)? pickImage;

  /// Over the new chat: today's plan, from Organize. Null: none.
  final WidgetBuilder? homeCard;

  /// Opens what [said] asks to open, if it asks that: says what it opens,
  /// or null when [said] is for the chat. A module or Settings opens at
  /// once (matched here, no AI); a note is looked for first. [leave] runs
  /// just before (voice mode closes itself).
  Future<String?> openPlace(BuildContext context, String said, {VoidCallback? leave}) async {
    final place = placeFor(said, modules);
    switch (place) {
      case null:
        return null;
      case OpenModule(:final module):
        leave?.call();
        if (context.mounted) openModule(context, module);
        return 'Opening ${module.title}';
      case OpenPath(:final path, :final label):
        leave?.call();
        if (context.mounted) openPath(context, path);
        return 'Opening $label';
      case FindNote(:final query):
        final find = findNote;
        if (find == null) return null;
        final String? to;
        try {
          to = await find(query);
        } on Object {
          return null;
        }
        if (to == null) return "I couldn't find notes about $query.";
        leave?.call();
        if (context.mounted) openPath(context, to);
        return 'Opening your notes on $query';
    }
  }

  /// The conversation on the Home screen, kept while the user visits modules.
  late final ChatController conversation = ChatController(chat);

  List<ShellModuleEntry> modulesIn(ShellMode mode) => [
    for (final m in modules)
      if (m.mode == mode) m,
  ];

}

/// Hands [ShellServices] to the shell's screens.
class ShellScope extends InheritedWidget {
  const ShellScope({super.key, required this.services, required super.child});

  final ShellServices services;

  static ShellServices of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<ShellScope>();
    assert(scope != null, 'No ShellScope above this widget');
    return scope!.services;
  }

  static ShellServices? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ShellScope>()?.services;

  @override
  bool updateShouldNotify(ShellScope oldWidget) =>
      services != oldWidget.services;
}
