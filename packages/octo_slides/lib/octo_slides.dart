/// OctoSlides — the AI slide-deck designer for the Octopilot app.
///
/// The shell needs [OctoSlidesModule]. The screens talk to an
/// [OctoSlidesRepository]: the API one (`octoslides-api`, backend-rs) or
/// [DemoOctoSlidesRepository], a designer played on the phone.
library;

export 'src/data/api_repository.dart';
export 'src/data/demo_repository.dart';
export 'src/data/models.dart';
export 'src/data/octo_slides_repository.dart';
export 'src/data/slide_themes.dart';
export 'src/guided/guided_slides_api.dart';
export 'src/guided/guided_slides_flow.dart';
export 'src/guided/guided_slides_models.dart';
export 'src/guided/slides_chrome.dart';
export 'src/octo_slides_api.dart';
export 'src/octo_slides_module.dart';
export 'src/presentation/chat_screen.dart' show ChatScreen, DeckFileAction;
export 'src/presentation/decks_page.dart';
export 'src/theme/os_theme.dart';
