import 'package:flutter/widgets.dart';
import 'package:ghostwriter/ghostwriter.dart';
import 'package:go_router/go_router.dart';
import 'package:guided_generation/guided_generation.dart';

/// The Essay Library's way into Essays (GhostWriter, its own server): the
/// projects and documents, making a project for an essay from another tool,
/// and opening one.
class GhostWriterEssaysBridge implements EssaysBridge {
  GhostWriterEssaysBridge(this.auth);

  final GwAuth auth;

  @override
  Future<List<EssaysProject>> projects() async => [for (final p in await GhostWriterHost.projects(auth: auth)) EssaysProject.fromJson(p)];

  @override
  Future<Map<String, dynamic>> document(String projectId) => GhostWriterHost.document(projectId, auth: auth);

  @override
  Future<void> seed(String id, {required String title, required String instruction, required Map<String, dynamic> document}) =>
      GhostWriterHost.seed(id, title: title, instruction: instruction, document: document, auth: auth);

  @override
  void open(BuildContext context, String id) => GoRouter.of(context).go('/ghostwriter?project=$id');
}
