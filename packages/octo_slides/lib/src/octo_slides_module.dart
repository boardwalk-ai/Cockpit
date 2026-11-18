import 'package:cockpit_module/cockpit_module.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'data/api_repository.dart';
import 'data/demo_repository.dart';
import 'data/octo_slides_repository.dart';
import 'octo_slides_api.dart';
import 'presentation/chat_screen.dart';
import 'presentation/deck_file_actions.dart';
import 'presentation/decks_page.dart';
import 'theme/os_theme.dart';

/// OctoSlides as a pluggable module of the Octopilot app (Create).
///
/// [idToken] is the host app's sign-in. [repository] is the designer: the
/// server (`octoslides-api`, shared with octopilotai.app), or the
/// [DemoOctoSlidesRepository] with `--dart-define=OCTOSLIDES_DEMO=true`.
/// [onFile] saves or shares a finished deck.
class OctoSlidesModule extends CockpitModule {
  OctoSlidesModule({this.idToken, OctoSlidesRepository? repository, DeckFileAction? onFile})
      : repository = repository ?? (_demo ? DemoOctoSlidesRepository() : ApiOctoSlidesRepository(idToken: idToken)),
        onFile = onFile ?? deckFileAction;

  static const _demo = bool.fromEnvironment('OCTOSLIDES_DEMO');

  final IdToken? idToken;
  final OctoSlidesRepository repository;
  final DeckFileAction? onFile;

  static const accent = Color(0xFFEF4444);

  @override
  String get id => 'octoslides';

  @override
  String get title => 'OctoSlides';

  @override
  String get description => 'Slide decks designed with AI.';

  @override
  IconData get icon => Icons.slideshow_rounded;

  @override
  Color? get accentColor => accent;

  @override
  String get rootPath => '/slides';

  @override
  bool get enabledByDefault => true;

  Widget _chat(BuildContext context, {String? deckId}) => OsThemeScope(
        child: ChatScreen(
          key: ValueKey(deckId ?? 'new'),
          repository: repository,
          deckId: deckId,
          onFile: onFile,
          onOpenDecks: () => context.push('$rootPath/decks'),
          onOpenDeck: (id) => context.push('$rootPath/d/$id'),
        ),
      );

  @override
  List<RouteBase> routes() => [
        GoRoute(path: rootPath, builder: (context, _) => _chat(context)),
        GoRoute(
          path: '$rootPath/decks',
          builder: (context, _) => OsThemeScope(
            child: DecksPage(
              repository: repository,
              onOpen: (id) => context.push('$rootPath/d/$id'),
              onNew: () => context.canPop() ? context.pop() : context.go(rootPath),
            ),
          ),
        ),
        GoRoute(path: '$rootPath/d/:id', builder: (context, state) => _chat(context, deckId: state.pathParameters['id'])),
      ];
}
