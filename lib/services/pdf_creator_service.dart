import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

class PdfCreatorService {
  Future<File> createTextPdf({
    required String title,
    required String body,
  }) async {
    final doc = pw.Document();
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        build: (context) => [
          pw.Text(
            title.isEmpty ? 'Spedo AI Document' : title,
            style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 16),
          pw.Text(body, style: const pw.TextStyle(fontSize: 13, lineSpacing: 4)),
        ],
      ),
    );
    return _savePdf(doc, 'spedo_text');
  }

  Future<File> createImagePdf(List<File> images) async {
    final doc = pw.Document();
    for (final imgFile in images) {
      final bytes = await imgFile.readAsBytes();
      final image = pw.MemoryImage(bytes);
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          build: (context) => pw.Center(
            child: pw.Image(image, fit: pw.BoxFit.contain),
          ),
        ),
      );
    }
    return _savePdf(doc, 'spedo_photos');
  }

  Future<File> _savePdf(pw.Document doc, String prefix) async {
    final dir = await getApplicationDocumentsDirectory();
    final ts = DateTime.now().millisecondsSinceEpoch;
    final file = File('${dir.path}/${prefix}_$ts.pdf');
    await file.writeAsBytes(await doc.save());
    return file;
  }
}
