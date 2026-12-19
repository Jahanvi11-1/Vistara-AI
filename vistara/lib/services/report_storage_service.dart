import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/contract_report.dart';

// ===========================================================================
// PLATFORM-CONDITIONAL IMPORTS
// dart.library.io is true on Android/iOS/desktop; absent on web.
// The stub provides the same function signatures so the web compiler is happy.
// ===========================================================================

import '_io_stub.dart'
    if (dart.library.io) '_io_impl.dart'
    as platform_io;

class ReportStorageService {
  static const String _reportsKey = 'vistara_saved_reports';

  // =========================================================================
  // PUBLIC: SAVE REPORT
  //
  // Web  : Builds the PDF bytes and stores metadata + base64 PDF in
  //         SharedPreferences (no filesystem access).
  // Native: Writes the PDF to the app documents directory, stores path in
  //         SharedPreferences (unchanged behaviour).
  // =========================================================================

  Future<String> saveReport(ContractReport report) async {
    final pdfBytes = await _createPdf(report);
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final safeName = _safeFilename(report.filename);

    if (kIsWeb) {
      // -----------------------------------------------------------------
      // WEB: Store the PDF as base64 inside SharedPreferences.
      //      No filesystem / path_provider calls.
      // -----------------------------------------------------------------
      final base64Pdf = base64Encode(pdfBytes);
      final pdfKey = 'vistara_pdf_${safeName}_$timestamp';

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(pdfKey, base64Pdf);

      await _saveMetadata(
        report: report,
        pdfPath: pdfKey, // "pdfPath" on web is actually the prefs key
        timestamp: timestamp,
      );

      return pdfKey;
    } else {
      // -----------------------------------------------------------------
      // NATIVE: Write the PDF to disk with path_provider.
      // We call the helper indirectly so the import is not referenced at
      // compile time on web.
      // -----------------------------------------------------------------
      final pdfPath = await _writeNativePdf(
        pdfBytes: pdfBytes,
        safeName: safeName,
        timestamp: timestamp,
      );

      await _saveMetadata(
        report: report,
        pdfPath: pdfPath,
        timestamp: timestamp,
      );

      return pdfPath;
    }
  }

  // =========================================================================
  // SAVE METADATA
  // =========================================================================

  Future<void> _saveMetadata({
    required ContractReport report,
    required String pdfPath,
    required int timestamp,
  }) async {
    final prefs = await SharedPreferences.getInstance();

    final existing =
        prefs.getStringList(_reportsKey) ?? <String>[];

    final savedReport = {
      'id': timestamp.toString(),
      'filename': report.filename,
      'savedAt': DateTime.fromMillisecondsSinceEpoch(timestamp).toIso8601String(),
      'pdfPath': pdfPath,
      'isWebKey': kIsWeb, // flag so we know how to open it later
      'report': report.toJson(),
    };

    existing.insert(0, jsonEncode(savedReport));

    await prefs.setStringList(_reportsKey, existing);
  }

  // =========================================================================
  // GET SAVED REPORTS
  // =========================================================================

  Future<List<SavedReport>> getSavedReports() async {
    final prefs = await SharedPreferences.getInstance();

    final items = prefs.getStringList(_reportsKey) ?? <String>[];

    final List<SavedReport> reports = [];

    for (final item in items) {
      try {
        final decoded = jsonDecode(item);
        if (decoded is Map) {
          reports.add(
            SavedReport.fromJson(Map<String, dynamic>.from(decoded)),
          );
        }
      } catch (_) {
        // Ignore corrupted individual entries.
      }
    }

    return reports;
  }

  // =========================================================================
  // DELETE REPORT
  // =========================================================================

  Future<void> deleteReport(SavedReport savedReport) async {
    final prefs = await SharedPreferences.getInstance();

    final items = prefs.getStringList(_reportsKey) ?? <String>[];

    final remaining = items.where((item) {
      try {
        final decoded = jsonDecode(item);
        return decoded['id'] != savedReport.id;
      } catch (_) {
        return true;
      }
    }).toList();

    await prefs.setStringList(_reportsKey, remaining);

    // Clean up the stored resource.
    if (kIsWeb) {
      // On web the pdfPath is a SharedPreferences key holding base64 data.
      await prefs.remove(savedReport.pdfPath);
    } else {
      // On native, delete the actual PDF file.
      await _deleteNativeFile(savedReport.pdfPath);
    }
  }

  // =========================================================================
  // LOAD PDF BYTES (used by SavedReportsScreen to open/share the PDF)
  //
  // Web  : Decodes the base64 value from SharedPreferences.
  // Native: Reads bytes from the filesystem.
  // =========================================================================

  Future<List<int>?> loadPdfBytes(SavedReport savedReport) async {
    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      final base64Str = prefs.getString(savedReport.pdfPath);
      if (base64Str == null) return null;
      return base64Decode(base64Str);
    } else {
      return _readNativeFile(savedReport.pdfPath);
    }
  }

  // =========================================================================
  // NATIVE-ONLY HELPERS
  // These functions reference path_provider and dart:io.  They are only ever
  // reached when kIsWeb == false, so the web compiler never tree-shakes them
  // in. We import them behind a lightweight conditional-import shim.
  // =========================================================================

  Future<String> _writeNativePdf({
    required List<int> pdfBytes,
    required String safeName,
    required int timestamp,
  }) async {
    // Deferred to avoid dart:io on web compile.
    return platform_io.writeNativePdf(
      pdfBytes: pdfBytes,
      safeName: safeName,
      timestamp: timestamp,
    );
  }

  Future<void> _deleteNativeFile(String path) async {
    return platform_io.deleteNativeFile(path);
  }

  Future<List<int>?> _readNativeFile(String path) async {
    return platform_io.readNativeFile(path);
  }

  // =========================================================================
  // PDF BUILDER (platform-independent)
  // =========================================================================

  Future<List<int>> _createPdf(ContractReport report) async {
    final document = pw.Document();

    document.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(36),
        build: (context) {
          return [
            // HEADER
            pw.Text(
              'VISTARA',
              style: pw.TextStyle(
                fontSize: 26,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.SizedBox(height: 4),
            pw.Text(
              'Contract Risk Analysis Report',
              style: const pw.TextStyle(fontSize: 15),
            ),
            pw.SizedBox(height: 24),

            // CONTRACT NAME + METHOD
            pw.Text(
              'Contract',
              style: pw.TextStyle(
                fontSize: 11,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.Text(report.filename),
            pw.SizedBox(height: 4),
            pw.Text(
              _extractionMethodLabel(report.extractionMethod),
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey600),
            ),
            pw.SizedBox(height: 18),

            // SCORE CARD
            pw.Container(
              padding: const pw.EdgeInsets.all(14),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(color: PdfColors.grey400),
                borderRadius: pw.BorderRadius.circular(8),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'Overall Safety Score',
                    style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                  ),
                  pw.SizedBox(height: 6),
                  pw.Text(
                    '${report.overallScore} / 100',
                    style: const pw.TextStyle(fontSize: 24),
                  ),
                  pw.SizedBox(height: 8),
                  pw.Text('Risk Level: ${report.riskLevel}'),
                ],
              ),
            ),
            pw.SizedBox(height: 18),

            // RISK BREAKDOWN
            pw.Text(
              'Risk Breakdown',
              style: pw.TextStyle(
                fontSize: 15,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.SizedBox(height: 8),
            pw.Text('High: ${report.highRiskCount}'),
            pw.Text('Medium: ${report.mediumRiskCount}'),
            pw.Text('Low: ${report.lowRiskCount}'),
            pw.SizedBox(height: 24),

            // PRIVACY AUDIT
            pw.Text(
              'Privacy Audit',
              style: pw.TextStyle(
                fontSize: 15,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.SizedBox(height: 8),
            pw.Text(
              report.redactionSummary.privacyAudit.totalRedacted > 0
                  ? '${report.redactionSummary.privacyAudit.totalRedacted} sensitive identifier(s) masked before AI analysis'
                  : '0 sensitive identifiers detected — PII filter was active',
              style: const pw.TextStyle(fontSize: 10),
            ),
            if (report.redactionSummary.privacyAudit.breakdown.isNotEmpty) ...[
              pw.SizedBox(height: 4),
              ...report.redactionSummary.privacyAudit.breakdown.entries.map(
                (e) => pw.Text(
                  '  • ${e.key}: ${e.value}',
                  style: const pw.TextStyle(fontSize: 9),
                ),
              ),
            ],
            pw.SizedBox(height: 24),

            // KEY DATES
            if (report.keyDatesAndObligations.isNotEmpty) ...[
              pw.Text(
                'Key Dates & Obligations',
                style: pw.TextStyle(
                  fontSize: 15,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.SizedBox(height: 8),
              ...report.keyDatesAndObligations.map(
                (d) => pw.Padding(
                  padding: const pw.EdgeInsets.only(bottom: 8),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        d.dateOrPeriod,
                        style: pw.TextStyle(
                          fontSize: 11,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.Text(
                        d.obligation,
                        style: const pw.TextStyle(fontSize: 10),
                      ),
                    ],
                  ),
                ),
              ),
              pw.SizedBox(height: 20),
            ],

            // MISSING PROTECTIONS
            if (report.missingProtections.isNotEmpty) ...[
              pw.Text(
                'Missing Protections',
                style: pw.TextStyle(
                  fontSize: 15,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.SizedBox(height: 8),
              ...report.missingProtections.map(
                (m) => pw.Padding(
                  padding: const pw.EdgeInsets.only(bottom: 5),
                  child: pw.Text(
                    '  • $m',
                    style: const pw.TextStyle(fontSize: 10),
                  ),
                ),
              ),
              pw.SizedBox(height: 20),
            ],

            pw.SizedBox(height: 24),

            // IDENTIFIED RISKS
            pw.Text(
              'Identified Risks',
              style: pw.TextStyle(
                fontSize: 15,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.SizedBox(height: 10),

            if (report.flaggedClauses.isEmpty)
              pw.Text('No significant risks detected.'),

            ...report.flaggedClauses.asMap().entries.map((entry) {
              final index = entry.key + 1;
              final risk = entry.value;

              return pw.Container(
                margin: const pw.EdgeInsets.only(bottom: 18),
                padding: const pw.EdgeInsets.all(12),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.grey400),
                  borderRadius: pw.BorderRadius.circular(7),
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      '$index. ${risk.category}',
                      style: pw.TextStyle(
                        fontSize: 13,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                    pw.SizedBox(height: 5),
                    pw.Text('Severity: ${risk.severity}'),
                    pw.SizedBox(height: 10),
                    pw.Text(
                      'Original Clause',
                      style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                    ),
                    pw.SizedBox(height: 4),
                    pw.Text(risk.clauseText),
                    pw.SizedBox(height: 10),
                    pw.Text(
                      'What this means',
                      style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                    ),
                    pw.SizedBox(height: 4),
                    pw.Text(risk.plainExplanation),
                    pw.SizedBox(height: 10),
                    pw.Text(
                      'Worst-case scenario',
                      style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                    ),
                    pw.SizedBox(height: 4),
                    pw.Text(risk.worstCaseScenario),
                    if (risk.hasCounterClause) ...[
                      pw.SizedBox(height: 10),
                      pw.Text(
                        'Suggested Safer Wording',
                        style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                      ),
                      pw.SizedBox(height: 4),
                      pw.Text(
                        risk.suggestedCounterClause,
                        style: const pw.TextStyle(
                          fontSize: 9,
                          color: PdfColors.blueGrey700,
                        ),
                      ),
                    ],
                  ],
                ),
              );
            }),

            pw.SizedBox(height: 10),
            pw.Text(
              'AI-assisted educational analysis — not legal advice.',
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey600),
            ),
          ];
        },
      ),
    );

    return document.save();
  }

  // =========================================================================
  // HELPERS
  // =========================================================================

  String _safeFilename(String filename) {
    final withoutExtension = filename.replaceFirst(RegExp(r'\.[^.]+$'), '');
    return withoutExtension
        .replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')
        .trim();
  }

  String _extractionMethodLabel(String method) {
    switch (method) {
      case 'hybrid_ocr':
        return 'Source: Scanned PDF (OCR)';
      case 'image_ocr':
        return 'Source: Image(s) with OCR';
      case 'raw_text':
        return 'Source: Pasted text';
      case 'native_pdf':
      default:
        return 'Source: PDF (native text)';
    }
  }
}

// =============================================================================
// SAVED REPORT MODEL
// =============================================================================

class SavedReport {
  final String id;
  final String filename;
  final DateTime savedAt;

  /// On native platforms this is a filesystem path.
  /// On web this is the SharedPreferences key holding the base64-encoded PDF.
  final String pdfPath;

  /// True when this report was saved on a web session.
  final bool isWebKey;

  final ContractReport report;

  SavedReport({
    required this.id,
    required this.filename,
    required this.savedAt,
    required this.pdfPath,
    this.isWebKey = false,
    required this.report,
  });

  factory SavedReport.fromJson(Map<String, dynamic> json) {
    return SavedReport(
      id: json['id']?.toString() ?? '',
      filename: json['filename']?.toString() ?? 'Saved Report',
      savedAt:
          DateTime.tryParse(json['savedAt']?.toString() ?? '') ?? DateTime.now(),
      pdfPath: json['pdfPath']?.toString() ?? '',
      isWebKey: json['isWebKey'] == true,
      report: ContractReport.fromJson(
        Map<String, dynamic>.from(json['report'] as Map),
      ),
    );
  }
}
