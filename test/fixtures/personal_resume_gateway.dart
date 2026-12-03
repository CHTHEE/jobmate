import 'dart:async';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:jobmate/features/profile/resume_repository.dart';

Uint8List pdf() => Uint8List.fromList('%PDF-1.4 fixture'.codeUnits);
XFile pdfFile(String name) => XFile.fromData(pdf(), name: name, path: name);

class TestResumes implements ResumeGateway {
  String role = 'job_seeker', status = 'active', verification = 'pending';
  bool validSession = true, loseFirstResponse = false;
  int uploads = 0;
  final saves = <String>[];
  final versions = <ResumeFile>[];
  Completer<void>? pending, uploadPending;
  Object? listError;
  @override
  void checkSession() {
    if (!validSession) throw StateError('Account changed.');
  }

  @override
  Future<Map<String, dynamic>> loadAccount() async => {
    'role': role,
    'status': status,
    'verification_status': verification,
  };
  @override
  Future<List<ResumeFile>> list() async {
    if (listError != null) throw listError!;
    return List.of(versions);
  }

  @override
  Future<void> upload(ResumeUpload file) async {
    checkSession();
    uploads++;
    if (uploadPending != null) await uploadPending!.future;
  }

  @override
  Future<void> save(ResumeUpload file) async {
    saves.add(file.id);
    if (pending != null) await pending!.future;
    checkSession();
    if (!versions.any((r) => r.id == file.id)) {
      versions.insert(
        0,
        ResumeFile(
          id: file.id,
          path: 'own/${file.id}/document.pdf',
          name: file.name,
          size: file.bytes.length,
          bucket: 'jobmate-resumes',
          uploadedAt: DateTime.now(),
        ),
      );
    }
    if (loseFirstResponse && saves.length == 1) {
      throw Exception('Lost response');
    }
  }

  @override
  Future<Uri> documentUrl(ResumeFile file) async =>
      Uri.parse('https://example.com/own-resume');
}
