import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:spedo_ai/core/localization/app_strings.dart';
import 'package:spedo_ai/providers/spedo_provider.dart';
import 'package:spedo_ai/services/pdf_creator_service.dart';

class PdfCreatorScreen extends StatefulWidget {
  const PdfCreatorScreen({super.key});

  @override
  State<PdfCreatorScreen> createState() => _PdfCreatorScreenState();
}

class _PdfCreatorScreenState extends State<PdfCreatorScreen> {
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _bodyController = TextEditingController();
  final PdfCreatorService _pdfService = PdfCreatorService();
  String _status = '';

  @override
  void dispose() {
    _titleController.dispose();
    _bodyController.dispose();
    super.dispose();
  }

  Future<void> _generateTextPdf() async {
    final file = await _pdfService.createTextPdf(
      title: _titleController.text.trim(),
      body: _bodyController.text.trim(),
    );
    if (mounted) {
      setState(() => _status = 'PDF saved: ${file.path}');
    }
  }

  Future<void> _generatePhotoPdf() async {
    final picker = ImagePicker();
    final picked = await picker.pickMultiImage();
    if (picked.isEmpty) return;
    final files = picked.map((e) => File(e.path)).toList();
    final pdf = await _pdfService.createImagePdf(files);
    if (mounted) {
      setState(() => _status = 'Photo PDF saved: ${pdf.path}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.watch<SpedoProvider>().languageCode;

    return Scaffold(
      appBar: AppBar(title: Text(AppStrings.t(lang, 'files_pdf'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _titleController,
            decoration: const InputDecoration(
              labelText: 'Document Title',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _bodyController,
            maxLines: 6,
            decoration: const InputDecoration(
              labelText: 'Text Content',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: _generateTextPdf,
            icon: const Icon(Icons.picture_as_pdf_rounded),
            label: Text(AppStrings.t(lang, 'create_pdf')),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _generatePhotoPdf,
            icon: const Icon(Icons.photo_library_rounded),
            label: const Text('Create PDF from Photos'),
          ),
          if (_status.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(_status, style: const TextStyle(color: Color(0xFF4ADE80))),
          ],
        ],
      ),
    );
  }
}
