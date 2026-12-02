import 'dart:async';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mime/mime.dart';

import '../../shared/widgets/app_workspace.dart';
import '../../shared/navigation/app_routes.dart';
import '../../shared/navigation/workspace_session.dart';
import '../../shared/widgets/loading_overlay.dart';
import '../../shared/widgets/mobile_back_action.dart';
import 'company_logo.dart';
import 'company_logo_editor.dart';
import 'company_profile_sections.dart';
import '../../shared/widgets/design_primitives.dart';

class CreateCompanyPage extends StatefulWidget {
  const CreateCompanyPage({super.key});

  @override
  State<CreateCompanyPage> createState() => _CreateCompanyPageState();
}

class _CreateCompanyPageState extends State<CreateCompanyPage> {
  // A. Services, controllers and page state
  final _supabase = Supabase.instance.client;
  final _user = Supabase.instance.client.auth.currentUser;

  final _formKey = GlobalKey<FormState>();

  final _nameController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _industryController = TextEditingController();
  final _locationController = TextEditingController();
  final _registrationController = TextEditingController();
  final _yearController = TextEditingController();
  final _websiteController = TextEditingController();
  final _contactEmailController = TextEditingController();
  final _contactPhoneController = TextEditingController();

  final _imagePicker = ImagePicker();

  Uint8List? _selectedLogoBytes;
  Uint8List? _savedLogoBytes;

  String? _logoMimeType;
  String? _logoExtension;

  bool _logoUploaded = false;
  bool _logoLoadFailed = false;

  bool _isLoading = true;
  bool _isWorking = false;
  String _message = 'Please wait...';
  String? _loadError;

  Map<String, dynamic>? _company;
  String _memberRole = '';
  String? _reviewComment;
  List<Map<String, dynamic>> _history = [];
  String? _historyError;
  bool _historyLoading = false;
  int _companyLoadRequest = 0;
  List<Map<String, dynamic>> _companyMemberships = [];
  String? _selectedCompanyId;

  Uint8List? _fileBytes;
  String? _fileName;
  bool _fileUploaded = false;

  // Frozen parameters for one submission attempt.
  Map<String, dynamic>? _attempt;
  List<String>? _savedInput;
  bool _leaving = false;
  bool _confirmingExit = false;

  List<String> get _input => [
    _nameController.text,
    _descriptionController.text,
    _industryController.text,
    _locationController.text,
    _registrationController.text,
    _yearController.text,
    _websiteController.text,
    _contactEmailController.text,
    _contactPhoneController.text,
  ];

  bool get _hasUnsavedInput =>
      _fileBytes != null ||
      _selectedLogoBytes != null ||
      _attempt != null ||
      (_savedInput != null && !listEquals(_input, _savedInput));

  Future<bool> _confirmLeave() async {
    if (_isWorking || _confirmingExit) return false;
    if (_leaving) return true;
    _confirmingExit = true;
    final leave = await confirmDiscardChanges(context, _hasUnsavedInput);
    _confirmingExit = false;
    if (mounted && leave) setState(() => _leaving = true);
    return leave;
  }

  Future<void> _navigate(String destination) async {
    if (await _confirmLeave() && mounted) context.go(destination);
  }

  Future<void> _back() async {
    if (!await _confirmLeave() || !mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) returnToPage(context, AppRoutes.home);
    });
  }

  bool get _isBusy => _isLoading || _isWorking;

  String get _status => (_company?['verification_status'] as String?) ?? '';

  bool get _eligible => _company == null
      ? _companyMemberships.isEmpty
      : _memberRole == 'owner' && _status == 'rejected';

  bool get _canEdit =>
      !_isBusy && _loadError == null && _eligible && _attempt == null;

  bool get _canSubmit =>
      !_isBusy &&
      _loadError == null &&
      _fileBytes != null &&
      (_eligible || _attempt != null);

  @override
  void initState() {
    super.initState();
    _loadCompany();
  }

  // B. Check that this is still the same signed-in user.
  User _requireUser() {
    final user = _user;

    if (user == null || _supabase.auth.currentUser?.id != user.id) {
      throw const FormatException(
        'Your session changed. Please reopen this page.',
      );
    }

    return user;
  }

  // C. Load membership and company before optional presentation data.
  Future<void> _loadCompany({String? selectedCompanyId}) async {
    final request = ++_companyLoadRequest;
    final memory = workspaceSession(_supabase);
    final revision = memory.revision;
    bool current() => mounted && request == _companyLoadRequest;
    setState(() {
      _isLoading = true;
      _loadError = null;
      _selectedCompanyId = selectedCompanyId ?? _selectedCompanyId;
    });

    try {
      final user = _requireUser();

      final profile = await _supabase
          .from('users')
          .select('role, status')
          .eq('user_id', user.id)
          .single();

      if (profile['status'] != 'active') {
        throw const FormatException('Your account is not active.');
      }

      if (profile['role'] != 'employer') {
        throw const FormatException(
          'Company registration is available only to Employer accounts.',
        );
      }

      final membershipRows = await _supabase
          .from('company_memberships')
          .select()
          .eq('user_id', user.id);
      final eligibleMemberships =
          List<Map<String, dynamic>>.from(membershipRows)
              .where(
                (row) =>
                    (row['membership_status'] == null ||
                        row['membership_status'] == 'active') &&
                    const ['owner', 'employer'].contains(row['member_role']),
              )
              .toList();
      if (!current()) return;
      _requireUser();
      if (eligibleMemberships.length > 1) {
        try {
          final companies = await _supabase
              .from('companies')
              .select('company_id,company_name')
              .inFilter(
                'company_id',
                eligibleMemberships.map((row) => row['company_id']).toList(),
              );
          final names = {
            for (final row in companies) row['company_id']: row['company_name'],
          };
          for (final row in eligibleMemberships) {
            row['company_name'] = names[row['company_id']];
          }
        } catch (_) {
          // The selected membership remains usable even if labels are unavailable.
        }
      }
      if (!current()) return;
      _requireUser();
      final remembered = selectedCompanyId ?? _selectedCompanyId;
      Map<String, dynamic>? membership;
      if (remembered != null) {
        membership = eligibleMemberships
            .where((row) => row['company_id'] == remembered)
            .firstOrNull;
        if (membership == null) {
          throw const FormatException(
            'Your Company membership is no longer active.',
          );
        }
      } else {
        final owners = eligibleMemberships
            .where((row) => row['member_role'] == 'owner')
            .toList();
        final preferred = owners.isNotEmpty ? owners : eligibleMemberships;
        if (preferred.length == 1) membership = preferred.single;
      }

      Map<String, dynamic>? company;

      if (membership != null) {
        company = await _supabase
            .from('companies')
            .select(
              'company_id, company_name, company_description, '
              'industry, location, verification_status, '
              'registration_number, established_year, website_url, '
              'contact_email, contact_phone, logo_storage_path',
            )
            .eq('company_id', membership['company_id'])
            .single();
      }

      _requireUser();
      if (!current()) return;
      if (revision != memory.revision) {
        throw const FormatException(
          'Your workspace changed. Reopen this page.',
        );
      }
      final isOwner = membership?['member_role'] == 'owner';

      setState(() {
        _companyMemberships = eligibleMemberships;
        _selectedCompanyId = membership?['company_id'] as String?;
        _company = company;
        _memberRole = (membership?['member_role'] as String?) ?? '';
        _reviewComment = null;
        _history = [];
        _historyError = null;
        _historyLoading = company != null && isOwner;
        _savedLogoBytes = null;
        _logoLoadFailed = false;

        // Keep retry parameters and displayed inputs unchanged.
        if (_attempt == null && company != null) {
          _nameController.text = (company['company_name'] as String?) ?? '';
          _descriptionController.text =
              (company['company_description'] as String?) ?? '';
          _industryController.text = (company['industry'] as String?) ?? '';
          _locationController.text = (company['location'] as String?) ?? '';
          _registrationController.text =
              (company['registration_number'] as String?) ?? '';

          _yearController.text = company['established_year']?.toString() ?? '';

          _websiteController.text = (company['website_url'] as String?) ?? '';

          _contactEmailController.text =
              (company['contact_email'] as String?) ?? '';

          _contactPhoneController.text =
              (company['contact_phone'] as String?) ?? '';
        }
        if (_savedInput == null || (company != null && _attempt == null)) {
          _savedInput = _input;
        }
      });
      final loadedCompany = company;
      if (loadedCompany != null) {
        bool currentCompany() =>
            current() &&
            revision == memory.revision &&
            identical(_company, loadedCompany) &&
            _supabase.auth.currentUser?.id == user.id;
        unawaited(_loadProfileLogo(loadedCompany, currentCompany));
        if (isOwner) {
          unawaited(
            _loadSubmissionHistory(loadedCompany, user.id, currentCompany),
          );
        }
      }
    } catch (error) {
      debugPrint('Company load failed: $error');

      if (!current()) return;

      setState(() {
        _loadError = error is FormatException
            ? error.message
            : 'Unable to load company details. Please try again.';
      });
    } finally {
      if (current()) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _loadProfileLogo(
    Map<String, dynamic> company,
    bool Function() current,
  ) async {
    final path = company['logo_storage_path'] as String?;
    if (path == null || path.isEmpty) return;
    try {
      final bytes = await loadCompanyLogo(_supabase, path);
      if (current()) setState(() => _savedLogoBytes = bytes);
    } catch (_) {
      if (current()) setState(() => _logoLoadFailed = true);
    }
  }

  Future<void> _loadSubmissionHistory(
    Map<String, dynamic> company,
    String actor,
    bool Function() current,
  ) async {
    try {
      final rows = await _supabase
          .from('company_verification_requests')
          .select('submitted_at, review_comment')
          .eq('company_id', company['company_id'])
          .eq('submitted_by', actor)
          .order('submitted_at', ascending: false)
          .limit(10);
      if (!current()) return;
      setState(() {
        _history = List<Map<String, dynamic>>.from(rows);
        if (company['verification_status'] == 'rejected') {
          _reviewComment = rows.firstOrNull?['review_comment'] as String?;
        }
      });
    } catch (_) {
      if (current()) {
        setState(() => _historyError = 'History could not be loaded.');
      }
    } finally {
      if (current()) setState(() => _historyLoading = false);
    }
  }

  // D. Choose and read one PDF.
  Future<void> _pickPdf() async {
    if (!_canEdit) return;

    setState(() {
      _isWorking = true;
      _message = 'Reading PDF...';
    });

    try {
      const pdfType = XTypeGroup(
        label: 'PDF',
        extensions: ['pdf'],
        mimeTypes: ['application/pdf'],
        uniformTypeIdentifiers: ['com.adobe.pdf'],
      );

      final file = await openFile(acceptedTypeGroups: [pdfType]);

      // The user cancelled the picker.
      if (file == null) return;

      final size = await file.length();

      if (size == 0 || size > 5 * 1024 * 1024) {
        throw const FormatException('Choose a non-empty PDF up to 5 MiB.');
      }

      if (file.name.runes.length > 255) {
        throw const FormatException('Please shorten the filename.');
      }

      final bytes = await file.readAsBytes();

      // Basic file-header check, not document verification.
      if (String.fromCharCodes(bytes.take(5)) != '%PDF-') {
        throw const FormatException('This file does not appear to be a PDF.');
      }

      if (!mounted) return;

      setState(() {
        _fileBytes = bytes;
        _fileName = file.name;
        _fileUploaded = false;
      });
    } on FormatException catch (error) {
      _showMessage(error.message);
    } catch (error) {
      debugPrint('Company PDF selection failed: $error');
      _showMessage('Unable to read this file.');
    } finally {
      if (mounted) {
        setState(() {
          _isWorking = false;
        });
      }
    }
  }

  Future<void> _pickLogo() async {
    if (!_canEdit) return;

    setState(() {
      _isWorking = true;
      _message = 'Reading company logo...';
    });

    try {
      final image = await _imagePicker.pickImage(
        source: ImageSource.gallery,
        // Alternative: ImageSource.camera.
        maxWidth: 800,
        maxHeight: 800,
        imageQuality: 90,
        requestFullMetadata: false,
      );

      if (image == null) return;

      final size = await image.length();

      if (size == 0 || size > 2 * 1024 * 1024) {
        throw const FormatException('Choose a non-empty logo up to 2 MiB.');
      }

      final bytes = await image.readAsBytes();

      final mimeType = lookupMimeType(image.name, headerBytes: bytes);

      const extensions = {
        'image/jpeg': 'jpg',
        'image/png': 'png',
        'image/webp': 'webp',
      };

      final extension = extensions[mimeType];

      if (extension == null) {
        throw const FormatException('Choose a JPG, PNG or WebP image.');
      }

      if (!mounted) return;

      _requireUser();

      setState(() {
        // Keep the company form and selected PDF; a logo selection is separate.
        _selectedLogoBytes = bytes;
        _logoMimeType = mimeType;
        _logoExtension = extension;
        _logoUploaded = false;
      });
    } on FormatException catch (error) {
      _showMessage(error.message);
    } catch (error) {
      debugPrint('Company logo selection failed: $error');
      _showMessage('Unable to read this image.');
    } finally {
      if (mounted) {
        setState(() {
          _isWorking = false;
        });
      }
    }
  }

  Future<void> _uploadOnce({
    required String bucket,
    required String path,
    required Uint8List bytes,
    required String contentType,
  }) async {
    try {
      await _supabase.storage
          .from(bucket)
          .uploadBinary(
            path,
            bytes,
            fileOptions: FileOptions(contentType: contentType, upsert: false),
          );
    } on StorageException catch (error) {
      final alreadyExists =
          error.statusCode == '409' ||
          error.error == 'Duplicate' ||
          error.error == 'ResourceAlreadyExists';

      if (!alreadyExists) rethrow;
    }
  }

  String? _optionalText(TextEditingController controller) {
    final value = controller.text.trim();
    return value.isEmpty ? null : value;
  }

  // E. Upload and submit, or retry the same attempt.
  Future<void> _submit() async {
    final bytes = _fileBytes;
    final filename = _fileName;

    if (!_canSubmit || bytes == null || filename == null) {
      return;
    }

    if (_attempt == null && _formKey.currentState?.validate() != true) {
      return;
    }

    setState(() {
      _isWorking = true;
      _message = 'Uploading PDF...';
    });

    try {
      final user = _requireUser();

      _attempt ??= Map<String, dynamic>.unmodifiable({
        'p_request_id': const Uuid().v4(),

        'p_company_name': _nameController.text.trim(),
        'p_company_description': _optionalText(_descriptionController),
        'p_industry': _optionalText(_industryController),
        'p_location': _optionalText(_locationController),
        'p_original_name': filename,

        'p_registration_number': _registrationController.text.trim(),

        'p_established_year': _yearController.text.trim().isEmpty
            ? null
            : int.tryParse(_yearController.text.trim(), radix: 10),

        'p_website_url': _optionalText(_websiteController),
        'p_contact_email': _optionalText(_contactEmailController),
        'p_contact_phone': _optionalText(_contactPhoneController),
      });

      final params = _attempt!;
      final requestId = params['p_request_id'] as String;
      final path = '${user.id}/$requestId/document.pdf';

      final logoBytes = _selectedLogoBytes;

      if (logoBytes != null && !_logoUploaded) {
        if (mounted) {
          setState(() {
            _message = 'Uploading company logo...';
          });
        }

        await _uploadOnce(
          bucket: 'jobmate-company-logos',
          path: '${user.id}/$requestId/logo.${_logoExtension!}',
          bytes: logoBytes,
          contentType: _logoMimeType!,
        );

        _logoUploaded = true;
      }

      if (!_fileUploaded) {
        if (mounted) {
          setState(() {
            _message = 'Uploading PDF...';
          });
        }

        await _uploadOnce(
          bucket: 'jobmate-company-verification',
          path: path,
          bytes: bytes,
          contentType: 'application/pdf',
        );

        _fileUploaded = true;
      }

      _requireUser();

      if (mounted) {
        setState(() {
          _message = 'Submitting company for review...';
        });
      }

      await _supabase.rpc('submit_company_for_review_v2', params: params);

      if (!mounted) return;

      setState(() {
        _attempt = null;
        _fileBytes = null;
        _fileName = null;
        _fileUploaded = false;
        _selectedLogoBytes = null;
        _logoMimeType = null;
        _logoExtension = null;
        _logoUploaded = false;
      });

      await _loadCompany();
      _showMessage('Your company submission has been recorded.');
    } on PostgrestException catch (error) {
      debugPrint('Company submission failed: $error');

      if (!mounted) return;

      if (error.code == 'P0001') {
        // Our Function explicitly rejected this call.
        // Its Database writes were rolled back.
        setState(() {
          _attempt = null;
          _fileUploaded = false;
          _logoUploaded = false;
        });

        _showMessage(error.message);
        await _loadCompany();
      } else {
        // Keep the same attempt when the outcome is uncertain.
        _showMessage('Unable to confirm submission. Please retry.');
      }
    } on StorageException catch (error) {
      debugPrint('Company upload failed: $error');
      _showMessage('Upload failed. Please retry.');
    } on FormatException catch (error) {
      _showMessage(error.message);
    } catch (error) {
      debugPrint('Company submission error: $error');
      _showMessage('Unable to confirm submission. Please retry.');
    } finally {
      if (mounted) {
        setState(() {
          _isWorking = false;
        });
      }
    }
  }

  String? _validateYear(String text) {
    if (text.isEmpty) return null;

    final year = int.tryParse(text, radix: 10);
    final currentYear = DateTime.now().year;

    if (year == null || year < 1 || year > currentYear) {
      return 'Enter a year from 1 to $currentYear.';
    }

    return null;
  }

  String? _validateWebsite(String text) {
    if (text.isEmpty) return null;

    final uri = Uri.tryParse(text);

    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        RegExp(r'\s').hasMatch(text)) {
      return 'Enter a website such as https://example.com.';
    }

    return null;
  }

  String? _validateContactEmail(String text) {
    if (text.isEmpty) return null;

    final pattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

    if (!pattern.hasMatch(text)) {
      return 'Enter a valid contact email.';
    }

    return null;
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    int? limit,
    bool isRequired = false,
    bool multiline = false,
    TextInputType keyboardType = TextInputType.text,
    String? hint,
    String? Function(String value)? extraValidator,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: TextFormField(
        controller: controller,
        onChanged: (_) => setState(() {}),
        enabled: _canEdit,
        maxLength: limit,
        minLines: multiline ? 3 : 1,
        maxLines: multiline ? 5 : 1,
        keyboardType: multiline ? TextInputType.multiline : keyboardType,
        decoration: InputDecoration(
          labelText: isRequired ? '$label *' : label,
          hintText: hint,
          border: const OutlineInputBorder(),
        ),
        validator: (value) {
          final text = (value ?? '').trim();

          if (isRequired && text.isEmpty) {
            return 'Please enter $label.';
          }

          if (limit != null && text.runes.length > limit) {
            return 'Use no more than $limit characters.';
          }

          return extraValidator?.call(text);
        },
      ),
    );
  }

  Widget _formPair(Widget first, Widget second) => LayoutBuilder(
    builder: (context, constraints) {
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      if (!constraints.hasBoundedWidth || constraints.maxWidth < 600 * scale) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [first, second],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: first),
          const SizedBox(width: 16),
          Expanded(child: second),
        ],
      );
    },
  );

  Widget _buildForm() {
    return Form(
      key: _formKey,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Company information',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 16),
          _formPair(
            _field(
              _nameController,
              'Company name',
              limit: 255,
              isRequired: true,
            ),
            _field(
              _registrationController,
              'Registration number',
              limit: 100,
              isRequired: true,
            ),
          ),
          _formPair(
            _field(_industryController, 'Industry', limit: 100),
            _field(_locationController, 'Location', limit: 255),
          ),
          _formPair(
            _field(
              _yearController,
              'Established year',
              limit: 4,
              keyboardType: TextInputType.number,
              hint: '2018',
              extraValidator: _validateYear,
            ),
            _field(
              _websiteController,
              'Website',
              keyboardType: TextInputType.url,
              hint: 'https://example.com',
              extraValidator: _validateWebsite,
            ),
          ),
          _field(
            _descriptionController,
            'Company description',
            multiline: true,
          ),

          _formPair(
            _field(
              _contactEmailController,
              'Company contact email',
              limit: 254,
              keyboardType: TextInputType.emailAddress,
              extraValidator: _validateContactEmail,
            ),
            _field(
              _contactPhoneController,
              'Company contact phone',
              limit: 30,
              keyboardType: TextInputType.phone,
            ),
          ),
          const Divider(height: 32),
          const Text(
            'Supporting document',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          const Text(
            'Upload one company supporting document. '
            'PDF only, maximum 5 MiB.',
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _canEdit ? _pickPdf : null,
            icon: const Icon(Icons.attach_file),
            label: Text(_fileName == null ? 'Choose PDF' : 'Replace PDF'),
          ),
          const SizedBox(height: 8),
          Text(_fileName ?? 'No file selected'),
          if (_fileBytes != null)
            Text('${(_fileBytes!.length / 1024).toStringAsFixed(0)} KiB'),
          const SizedBox(height: 20),
          if (_attempt != null) ...[
            const Text(
              'This submission has not been confirmed. '
              'Details are locked so you can retry.',
            ),
            const SizedBox(height: 12),
          ],
          FilledButton(
            onPressed: _canSubmit ? _submit : null,
            child: Text(
              _attempt != null
                  ? 'Retry submission'
                  : _company == null
                  ? 'Create and submit'
                  : 'Resubmit for review',
            ),
          ),
        ],
      ),
    );
  }

  String _statusLabel(String status) {
    const labels = {
      'not_submitted': 'Not submitted',
      'pending': 'Pending review',
      'verified': 'Verified',
      'rejected': 'Rejected',
    };

    return labels[status] ?? 'Unknown';
  }

  void _showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    _industryController.dispose();
    _locationController.dispose();
    _registrationController.dispose();
    _yearController.dispose();
    _websiteController.dispose();
    _contactEmailController.dispose();
    _contactPhoneController.dispose();
    super.dispose();
  }

  Widget _buildLogo() {
    final company = _company;
    if (company != null && _user != null) {
      return CompanyLogoEditor(
        key: ValueKey(company['company_id']),
        headerContent: _profileIdentity(),
        gateway: SupabaseCompanyLogoGateway(
          _supabase,
          companyId: company['company_id'] as String,
          actorId: _user.id,
        ),
        canEdit:
            !_isBusy &&
            _loadError == null &&
            _memberRole == 'owner' &&
            _attempt == null,
        currentPath: company['logo_storage_path'] as String?,
        initialBytes: _savedLogoBytes,
        showRequestStatus: _memberRole == 'owner',
        onBusyChanged: (working) {
          if (!mounted) return;
          setState(() {
            _isWorking = working;
            _message = 'Submitting company photo for review...';
          });
        },
      );
    }
    final bytes = _selectedLogoBytes ?? _savedLogoBytes;
    final colors = Theme.of(context).colorScheme;

    final photo = Tooltip(
      message: _canEdit ? 'Choose company logo' : 'Company logo',
      child: Material(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _canEdit ? _pickLogo : null,
          child: SizedBox.square(
            dimension: 96,
            child: Stack(
              children: [
                Positioned.fill(
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: bytes == null
                        ? const Icon(Icons.business_outlined, size: 44)
                        : Image.memory(
                            bytes,
                            fit: BoxFit.contain,
                            errorBuilder: (_, _, _) => const Icon(
                              Icons.broken_image_outlined,
                              size: 40,
                            ),
                          ),
                  ),
                ),
                if (_canEdit)
                  Positioned(
                    right: 4,
                    bottom: 4,
                    child: CircleAvatar(
                      radius: 14,
                      backgroundColor: colors.primary,
                      foregroundColor: colors.onPrimary,
                      child: const Icon(Icons.edit_outlined, size: 15),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _profileIdentity(),
        const SizedBox(height: 8),
        const Text('Company logo (optional). JPG, PNG or WebP · Max 2 MiB.'),
        if (bytes == null && _logoLoadFailed) const Text('Logo unavailable.'),
        if (_canEdit) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _pickLogo,
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: Text(bytes == null ? 'Choose photo' : 'Edit photo'),
              ),
              if (_selectedLogoBytes != null)
                TextButton(
                  onPressed: () {
                    setState(() {
                      _selectedLogoBytes = null;
                      _logoMimeType = null;
                      _logoExtension = null;
                      _logoUploaded = false;
                    });
                  },
                  child: const Text('Clear new selection'),
                ),
            ],
          ),
        ],
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        if (!constraints.hasBoundedWidth ||
            constraints.maxWidth < 360 * scale) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [photo, const SizedBox(height: 12), info],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            photo,
            const SizedBox(width: 20),
            Expanded(child: info),
          ],
        );
      },
    );
  }

  Widget _profileIdentity() {
    final company = _company;
    final theme = Theme.of(context);
    final name = company?['company_name']?.toString().trim() ?? '';
    final metadata = [
      for (final key in ['industry', 'location'])
        if ((company?[key]?.toString().trim() ?? '').isNotEmpty)
          company![key].toString().trim(),
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          name.isNotEmpty ? name : 'Set up your company',
          style: theme.textTheme.headlineSmall,
        ),
        if (metadata.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(metadata, style: theme.textTheme.bodyMedium),
        ],
        if (company != null) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              WorkspaceStatus(_status),
              Text(
                'Your membership: ${workspaceLabel(_memberRole)}',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ] else ...[
          const SizedBox(height: 4),
          const Text(
            'Add your company details and a supporting PDF for review.',
          ),
        ],
      ],
    );
  }

  Widget _infoGrid(List<(String, String)> fields) => LayoutBuilder(
    builder: (context, constraints) {
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final twoColumns =
          constraints.hasBoundedWidth && constraints.maxWidth >= 560 * scale;
      if (!twoColumns) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final item in fields)
              WorkspaceInfo(item.$1, _company![item.$2]?.toString() ?? ''),
          ],
        );
      }
      return Wrap(
        spacing: 24,
        runSpacing: 4,
        children: [
          for (final item in fields)
            SizedBox(
              width: (constraints.maxWidth - 24) / 2,
              child: WorkspaceInfo(
                item.$1,
                _company![item.$2]?.toString() ?? '',
              ),
            ),
        ],
      );
    },
  );

  Widget _companyDetails() => WorkspaceCard(
    title: 'Company information',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _infoGrid(const [
          ('Company name', 'company_name'),
          ('Registration number', 'registration_number'),
          ('Industry', 'industry'),
          ('Location', 'location'),
          ('Established year', 'established_year'),
          ('Website', 'website_url'),
          ('Contact email', 'contact_email'),
          ('Contact phone', 'contact_phone'),
        ]),
        const Divider(height: 24),
        WorkspaceInfo(
          'Description',
          _company!['company_description']?.toString() ?? '',
        ),
      ],
    ),
  );

  String _submissionDate(dynamic value) {
    final parsed = value is String ? DateTime.tryParse(value)?.toLocal() : null;
    if (parsed == null) return 'Not available';
    final format = MaterialLocalizations.of(context);
    return '${format.formatMediumDate(parsed)}, ${format.formatTimeOfDay(TimeOfDay.fromDateTime(parsed), alwaysUse24HourFormat: true)}';
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _leaving || (!_isWorking && !_hasUnsavedInput),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: LoadingOverlay(
        isLoading: _isWorking,
        message: _message,
        child: AppWorkspace(
          title: 'Company profile',
          path: AppRoutes.company,
          role: _loadError == null && !_isLoading ? 'employer' : '',
          navigationLocked: _isWorking,
          onNavigate: _navigate,
          loadingLabel: _isLoading ? 'Loading company details' : null,
          child: WorkspaceContent(
            maxWidth: 1100,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const PageHeading(
                  title: 'Company profile',
                  description:
                      'Manage your company information and verification.',
                ),
                if (_loadError != null)
                  WorkspaceCard(
                    title: 'Company unavailable',
                    child: Column(
                      children: [
                        Text(_loadError!),
                        const SizedBox(height: 16),
                        OutlinedButton(
                          onPressed: _isBusy ? null : _loadCompany,
                          child: const Text('Try again'),
                        ),
                      ],
                    ),
                  )
                else ...[
                  if (_companyMemberships.length > 1)
                    WorkspaceCard(
                      title: 'Company context',
                      subtitle:
                          'Choose which Company profile to view or manage.',
                      child: DropdownButtonFormField<String>(
                        initialValue: _selectedCompanyId,
                        decoration: const InputDecoration(labelText: 'Company'),
                        items: [
                          for (final membership in _companyMemberships)
                            DropdownMenuItem(
                              value: membership['company_id'] as String,
                              child: Text(
                                '${membership['company_name'] ?? membership['company_id']} · ${membership['member_role']}',
                              ),
                            ),
                        ],
                        onChanged: _isBusy
                            ? null
                            : (value) async {
                                if (value == null ||
                                    value == _selectedCompanyId) {
                                  return;
                                }
                                if (_hasUnsavedInput &&
                                    !await confirmDiscardChanges(
                                      context,
                                      true,
                                    )) {
                                  return;
                                }
                                if (!mounted) return;
                                await _loadCompany(selectedCompanyId: value);
                              },
                      ),
                    ),
                  if (_companyMemberships.length > 1)
                    const SizedBox(height: 20),
                  if (_company != null || _companyMemberships.length <= 1) ...[
                    Card.outlined(
                      margin: EdgeInsets.zero,
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: _buildLogo(),
                      ),
                    ),
                    const SizedBox(height: 20),
                  ],
                  if (_company == null) ...[
                    if (_companyMemberships.length > 1)
                      const WorkspaceCard(
                        title: 'Select a Company',
                        child: Text(
                          'Choose a Company above to load its profile.',
                        ),
                      )
                    else ...[
                      const WorkspaceCard(
                        title: 'Set up your company',
                        subtitle: 'Your personal account and company profile are separate.',
                        child: Text(
                          'Submit your company details and a supporting PDF for review. Your employer account becomes the permanent company owner.',
                        ),
                      ),
                      const SizedBox(height: 20),
                    ],
                  ] else ...[
                    _companyDetails(),
                    const SizedBox(height: 20),
                    WorkspaceCard(
                      title: 'Company verification',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text('Status: ${_statusLabel(_status)}'),
                          const SizedBox(height: 12),
                          Text(
                            _status == 'pending'
                                ? 'Your company is awaiting review. Changes are locked during review.'
                                : _status == 'verified'
                                ? 'Your company is verified. Verification does not change your membership permissions.'
                                : _memberRole == 'owner' &&
                                      _status == 'rejected'
                                ? 'Review the feedback and resubmit your supporting document below.'
                                : 'Available actions depend on your company membership and review status.',
                          ),
                          if ((_reviewComment ?? '').trim().isNotEmpty) ...[
                            const Divider(height: 32),
                            WorkspaceInfo(
                              'Latest review comment',
                              _reviewComment!,
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                  ],
                  if (_company != null || _companyMemberships.length <= 1) ...[
                    if (_eligible || _attempt != null)
                      WorkspaceCard(
                        title: _company == null
                            ? 'Company registration'
                            : 'Resubmit for review',
                        child: _buildForm(),
                      )
                    else if (_company != null || _companyMemberships.isEmpty)
                      WorkspaceCard(
                        title: 'Supporting documents',
                        child: Text(
                          _status == 'pending'
                              ? 'Submitted for review. Changes are locked while review is pending.'
                              : _memberRole != 'owner'
                              ? 'Company submission and resubmission actions belong to the owner.'
                              : 'This workflow supports registration and resubmission after rejection.',
                        ),
                      ),
                    if (_company != null) ...[
                      const SizedBox(height: 20),
                      CompanyProfileSections(
                        key: ValueKey(
                          'company-profile-${_company!['company_id']}',
                        ),
                        companyId: _company!['company_id'] as String,
                        canEdit:
                            _memberRole == 'owner' || _memberRole == 'employer',
                      ),
                    ],
                    if (_company != null && _memberRole == 'owner') ...[
                      const SizedBox(height: 20),
                      WorkspaceCard(
                        title: 'Your submission history',
                        subtitle: 'Your latest 10 company submissions. Review information is shown only when available.',
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (_historyLoading)
                              const Text('Loading submission history…')
                            else if (_historyError != null)
                              Text(_historyError!)
                            else if (_history.isEmpty)
                              const Text('No submissions available.')
                            else
                              for (final entry in _history) ...[
                                WorkspaceInfo(
                                  'Submitted',
                                  _submissionDate(entry['submitted_at']),
                                ),
                                WorkspaceInfo(
                                  'Review comment',
                                  entry['review_comment'] as String? ??
                                      'No review comment available',
                                ),
                                const Divider(),
                              ],
                          ],
                        ),
                      ),
                    ],
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
