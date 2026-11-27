/// Guided Generation for the Octopilot phone app.
library;

import 'package:go_router/go_router.dart';

import 'src/library/library_api.dart';
import 'src/library/library_page.dart';
import 'src/start_page.dart';

export 'src/api.dart' show GuidedApi, GuidedApiException, guidedApiProvider;
export 'src/draft_store.dart' show DraftStore, draftStoreProvider;
export 'src/host.dart';
export 'src/models.dart';
export 'src/start_page.dart' show GuidedStartPage, guidedGreetings;
export 'src/outlines_page.dart' show GuidedOutlinesPage;
export 'src/config_page.dart' show GuidedConfigPage;
export 'src/config_models.dart';
export 'src/format_page.dart' show GuidedFormatPage;
export 'src/generation_page.dart' show GuidedGenerationPage;
export 'src/preview_page.dart' show GuidedPreviewPage;
export 'src/humanizer_page.dart' show GuidedHumanizerPage;
export 'src/editor_page.dart' show GuidedEditorPage;
export 'src/export_page.dart' show GuidedExportPage;
export 'src/library/essay_session.dart' show EssaySession, essaySessionProvider, EssayLockState;
export 'src/library/library_api.dart' show LibraryApi, LibraryEssay, EssayLock, libraryApiProvider, libraryPath;
export 'src/library/library_page.dart' show LibraryPage;
export 'src/library/essays_bridge.dart' show EssaysBridge, EssaysProject, EssaysLibraryLink, essaysBridgeProvider, essaysOpened;
export 'src/generation_models.dart' show GuidedEssay, RubricGrade, CriterionGrade, octoCharge;

/// The module: its route in the app.
class GuidedGenerationModule {
  const GuidedGenerationModule();

  static const id = 'guided_generation';
  static const title = 'Guided Generation';
  static const rootPath = '/guided';

  List<RouteBase> routes() => [
        GoRoute(path: rootPath, builder: (_, s) => GuidedStartPage(resume: s.uri.queryParameters['resume'] == '1')),
      ];
}

/// The Library module: every essay from Essays, Guided Generation and Doc
/// Oct on one shelf.
class LibraryModule {
  const LibraryModule();

  static const id = 'library';
  static const title = 'Library';
  static const rootPath = libraryPath;

  List<RouteBase> routes() => [
        GoRoute(path: rootPath, builder: (_, _) => const LibraryPage()),
      ];
}
