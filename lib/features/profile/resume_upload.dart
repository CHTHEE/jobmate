import 'package:file_selector/file_selector.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import 'resume_repository.dart';

/// One pending PDF and its retry state, shared by both resume entry points.
class ResumeUploadDraft {
  ResumeUpload? file;
  bool retryRequired = false;
  bool _uploaded = false;

  void clear() {
    file = null;
    retryRequired = false;
    _uploaded = false;
  }

  Future<void> choose(
    void Function() checkSession, {
    Future<XFile?> Function()? pickFile,
  }) async {
    checkSession();
    const type = XTypeGroup(
      label: 'PDF',
      extensions: ['pdf'],
      mimeTypes: ['application/pdf'],
      uniformTypeIdentifiers: ['com.adobe.pdf'],
    );
    final selected =
        await (pickFile?.call() ?? openFile(acceptedTypeGroups: [type]));
    checkSession();
    if (selected == null) return;
    if (await selected.length() > maxResumeBytes) {
      throw const FormatException('Choose a PDF of at most 5 MiB.');
    }
    checkSession();
    final bytes = await selected.readAsBytes();
    checkSession();
    validateResume(selected.name, bytes);
    file = ResumeUpload(
      id: const Uuid().v4(),
      name: selected.name,
      bytes: bytes,
    );
    _uploaded = false;
  }

  Future<String> save(
    ResumeGateway gateway,
    void Function() checkSession,
  ) async {
    checkSession();
    final pending = file!;
    retryRequired = true;
    if (!_uploaded) {
      await gateway.upload(pending);
      checkSession();
      _uploaded = true;
    }
    try {
      await gateway.save(pending);
      checkSession();
    } on PostgrestException catch (error) {
      checkSession();
      if (error.code == 'P0001') retryRequired = false;
      rethrow;
    }
    clear();
    return pending.id;
  }
}

String resumeUploadError(Object error, {required bool saving}) {
  if (error is StateError) return error.message.toString();
  if (!saving && error is FormatException) return error.message;
  if (saving && error is PostgrestException && error.code == 'P0001') {
    return error.message;
  }
  return saving
      ? 'Unable to confirm the save. Your selected file is kept; retry the same resume.'
      : 'Unable to read this PDF. Please try again.';
}
