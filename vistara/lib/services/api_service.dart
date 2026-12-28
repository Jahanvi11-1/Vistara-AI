import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../models/contract_report.dart';

class ApiService {
  // ============================================================
  // BACKEND URL
  // ============================================================

  static String get baseUrl {
    if (kIsWeb) {
      return 'http://127.0.0.1:8000';
    }

    if (defaultTargetPlatform == TargetPlatform.android) {
      return 'http://10.0.2.2:8000';
    }

    return 'http://127.0.0.1:8000';
  }

  // ============================================================
  // HELPERS
  // ============================================================

  /// Returns the correct [MediaType] for a given filename extension so that
  /// multipart uploads send `image/jpeg` etc. instead of the default
  /// `application/octet-stream`.
  static MediaType _mediaTypeFromName(String name) {
    final ext = name.toLowerCase().split('.').last;
    const map = {
      'jpg': 'jpeg',
      'jpeg': 'jpeg',
      'png': 'png',
      'webp': 'webp',
    };
    final subtype = map[ext];
    if (subtype == null) return MediaType('application', 'octet-stream');
    return MediaType('image', subtype);
  }

  // ============================================================
  // ANALYZE CONTRACT
  // ============================================================
Future<Map<String, dynamic>> analyzeContract({
    Uint8List? fileBytes,
    String? filename,
    List<({Uint8List bytes, String name})>? imageFiles,
    String? text,
    bool isMock = false,
    bool redactPii = true,
  }) async {
    final hasFile = fileBytes != null;
    final hasImages = imageFiles != null && imageFiles.isNotEmpty;
    final hasText = text != null && text.trim().isNotEmpty;

    if (!hasFile && !hasImages && !hasText) {
      throw Exception(
        'Please upload a document, image(s), or enter contract text.',
      );
    }

    final uri = Uri.parse(
      '$baseUrl/analyze?mock=$isMock&redact_pii=$redactPii',
    );

    final request = http.MultipartRequest(
      'POST',
      uri,
    );

    // ============================================================
    // PDF / FILE
    // ============================================================

    if (hasFile) {
      request.files.add(
        http.MultipartFile.fromBytes(
          'file',
          fileBytes,
          filename: filename ?? 'contract.pdf',
        ),
      );
    }

    // ============================================================
    // IMAGES
    // ============================================================

    if (hasImages) {
      for (final img in imageFiles) {
        request.files.add(
          http.MultipartFile.fromBytes(
            'images',
            img.bytes,
            filename: img.name,
            contentType: _mediaTypeFromName(img.name),
          ),
        );
      }
    }

    // ============================================================
    // TEXT
    // ============================================================

    if (hasText) {
      // ignore: unnecessary_non_null_assertion
      request.fields['text'] = text!.trim();
    }

    try {
      debugPrint('========================================');
      debugPrint('VISTARA API REQUEST');
      debugPrint('URL: $uri');
      debugPrint('File: ${filename ?? "none"}');
      debugPrint('File bytes: ${fileBytes?.length ?? 0}');
      debugPrint('Images: ${imageFiles?.length ?? 0}');
      debugPrint('Has text: $hasText');
      debugPrint('Mock: $isMock');
      debugPrint('Redact PII: $redactPii');
      debugPrint('========================================');

      // ==========================================================
      // SEND REQUEST (with 120-second timeout across all platforms)
      // ==========================================================

      final streamedResponse = await request.send().timeout(
        const Duration(seconds: 120),
        onTimeout: () {
          throw AiOverloadedException(
            message:
                'The request timed out. The server may be busy — please retry.',
          );
        },
      );

      final response = await http.Response.fromStream(
        streamedResponse,
      );

      debugPrint(
        'Response status: ${response.statusCode}',
      );

      debugPrint(
        'Response body: ${response.body}',
      );

      // ==========================================================
      // SUCCESS
      // ==========================================================

      if (response.statusCode == 200) {
        try {
          final decoded = jsonDecode(response.body);

          if (decoded is! Map<String, dynamic>) {
            throw Exception(
              'Backend returned an unexpected response format.',
            );
          }

          return decoded;
        } catch (e) {
          throw Exception(
            'Could not read the analysis result from the backend.',
          );
        }
      }

      // ==========================================================
      // BACKEND ERROR
      // ==========================================================

      String errorMessage = 'Failed to analyze contract.';
      String? errorCode;
      int? retryAfterSeconds;

      final retryHeader = response.headers['retry-after'];
      if (retryHeader != null) {
        retryAfterSeconds = int.tryParse(retryHeader.trim());
      }

      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          final detail = decoded['detail'];
          if (detail is Map<String, dynamic>) {
            errorCode = detail['error_code']?.toString();
            errorMessage = detail['message']?.toString() ?? errorMessage;
            retryAfterSeconds ??= int.tryParse(
              detail['retry_after_seconds']?.toString() ?? '',
            );
          } else if (detail != null) {
            errorMessage = detail.toString();
          }
        }
      } catch (_) {
        errorMessage = response.body.isNotEmpty
            ? response.body
            : 'Server returned an empty error response.';
      }

      if (response.statusCode == 401) {
        errorMessage = 'Gemini authentication failed. Please check the API key.';
      } else if (response.statusCode == 429 ||
          response.statusCode == 503 ||
          errorCode == 'AI_OVERLOADED') {
        final waitHint = retryAfterSeconds != null && retryAfterSeconds > 0
            ? ' Please wait ~$retryAfterSeconds seconds and retry.'
            : '';
        throw AiOverloadedException(
          message: errorMessage.isNotEmpty
              ? '$errorMessage$waitHint'
              : 'The AI analysis service is temporarily busy.$waitHint',
          retryAfterSeconds: retryAfterSeconds,
        );
      } else if (response.statusCode >= 500) {
        errorMessage = 'The Vistara backend encountered an error:\n$errorMessage';
      }

      throw Exception(errorMessage);
    } catch (e) {
      debugPrint(
        '========================================',
      );

      debugPrint(
        'VISTARA API ERROR',
      );

      debugPrint(
        e.toString(),
      );

      debugPrint(
        '========================================',
      );

      // Don't double-wrap our own useful error.
      if (e is Exception) {
        rethrow;
      }

      throw Exception(
        'Unable to analyze the document: $e',
      );
    }
  }
}

// =============================================================================
// CUSTOM EXCEPTION — AI OVERLOADED
// =============================================================================

/// Thrown when the backend returns a 429 / 503 / AI_OVERLOADED error so the UI
/// can show a targeted "Retry or Load Demo" state instead of a generic snackbar.
class AiOverloadedException implements Exception {
  final String message;
  final int? retryAfterSeconds;

  const AiOverloadedException({
    this.message = 'The AI analysis service is temporarily busy.',
    this.retryAfterSeconds,
  });

  @override
  String toString() => message;
}

// =============================================================================
// DEMO REPORT (FALLBACK FOR PRESENTATIONS / OVERLOAD)
// =============================================================================

/// Returns a realistic pre-built [ContractReport] so live presentations
/// never stall when Gemini is unavailable.
ContractReport getDemoReport() {
  return ContractReport(
    filename: 'Demo — SaaS Service Agreement.pdf',
    overallScore: 42,
    riskLevel: 'High',
    highRiskCount: 3,
    mediumRiskCount: 2,
    lowRiskCount: 1,
    extractionMethod: 'native_pdf',
    redactionSummary: RedactionSummary(
      redactedCount: 5,
      redactedTypes: const ['PHONE', 'PAN_CARD', 'EMAIL', 'AADHAAR'],
      sanitizedPreview:
          'Service Agreement between [REDACTED_EMAIL] and Provider Inc...',
      privacyAudit: PrivacyAudit(
        totalRedacted: 5,
        breakdown: const {'PHONE': 2, 'PAN_CARD': 1, 'EMAIL': 1, 'AADHAAR': 1},
      ),
    ),
    keyDatesAndObligations: const [
      KeyDateObligation(
        dateOrPeriod: '30 days before renewal',
        obligation:
            'Written notice required to cancel auto-renewal; failure to notify extends contract by 12 months.',
      ),
      KeyDateObligation(
        dateOrPeriod: '7 days after invoice',
        obligation:
            'Payment due; late payments attract 2 % monthly interest.',
      ),
      KeyDateObligation(
        dateOrPeriod: '90-day lock-in period',
        obligation:
            'No termination permitted during the initial 90 days regardless of service issues.',
      ),
    ],
    missingProtections: const [
      'No liability cap — vendor exposure is unlimited.',
      'No dispute jurisdiction or arbitration clause specified.',
      'Missing data breach notification obligation on the vendor side.',
      'No SLA (Service Level Agreement) or uptime guarantee.',
      'No provision for price change notice period.',
    ],
    flaggedClauses: [
      ClauseRisk(
        clauseText:
            'The service shall automatically renew for successive one-year terms '
            'unless either party provides written notice of non-renewal at least '
            '30 days prior to the end of the then-current term.',
        severity: 'High',
        category: 'Automatic Renewal',
        plainExplanation:
            'Your subscription renews every year without asking you. '
            'Miss the 30-day cancellation window and you are locked in '
            'for another full year.',
        worstCaseScenario:
            'You forget to send the cancellation notice. The contract '
            'auto-renews and you are billed for 12 months you did not intend '
            'to use, with no refund clause.',
        suggestedCounterClause:
            'Either party may terminate this agreement at any time with 30 days '
            'written notice, with fees prorated to the actual termination date.',
        evidenceVerified: true,
        matchConfidence: 0.97,
        matchedPage: 3,
      ),
      ClauseRisk(
        clauseText:
            'Provider reserves the right to modify these terms at any time. '
            'Continued use of the service after such modifications constitutes '
            'acceptance of the revised terms.',
        severity: 'High',
        category: 'Unilateral Modification',
        plainExplanation:
            'The vendor can change the contract rules without your explicit '
            'agreement — just continuing to log in counts as acceptance.',
        worstCaseScenario:
            'Provider silently adds new data-sharing clauses or raises prices '
            'mid-contract. By logging in you have legally accepted them.',
        suggestedCounterClause:
            'Material changes to these terms require 30 days advance written '
            'notice; continued use constitutes acceptance only of non-material '
            'changes.',
        evidenceVerified: true,
        matchConfidence: 0.95,
        matchedPage: 5,
      ),
      ClauseRisk(
        clauseText:
            'In no event shall either party\'s liability exceed the fees paid '
            'in the preceding one-month period.',
        severity: 'High',
        category: 'Liability Cap',
        plainExplanation:
            'If the vendor causes you a major loss, the most they owe you is '
            'one month of your subscription fee — often just a few thousand '
            'rupees regardless of actual damage.',
        worstCaseScenario:
            'A data breach exposes your customer records. Your actual loss is '
            '₹50 lakh in regulatory fines but the vendor only owes you one '
            'month\'s fee under this cap.',
        suggestedCounterClause:
            'Liability cap shall be the greater of fees paid in the preceding '
            '12 months or ₹10,00,000, whichever is higher, for direct damages.',
        evidenceVerified: true,
        matchConfidence: 0.99,
        matchedPage: 7,
      ),
      ClauseRisk(
        clauseText:
            'All invoices are payable within 7 days of the invoice date. '
            'Overdue amounts shall accrue interest at 2% per month.',
        severity: 'Medium',
        category: 'Payment Terms',
        plainExplanation:
            'You have only 7 days to pay each invoice — unusually short — and '
            'unpaid balances grow at 24 % annual interest.',
        worstCaseScenario:
            'An invoice goes unnoticed over a holiday. Within two months the '
            'debt has grown by 4 % and the vendor may suspend your service.',
        suggestedCounterClause:
            'Invoices are payable within 30 days. Overdue amounts shall accrue '
            'interest at 1 % per month after a 10-day cure period.',
        evidenceVerified: true,
        matchConfidence: 0.93,
        matchedPage: 4,
      ),
      ClauseRisk(
        clauseText:
            'Provider may share aggregated, anonymised usage data with third-party '
            'analytics partners to improve the service.',
        severity: 'Medium',
        category: 'Data Sharing',
        plainExplanation:
            'Your usage patterns can be shared externally. "Anonymised" and '
            '"aggregated" are not legally defined here — there is no audit right.',
        worstCaseScenario:
            'Usage data is re-identified by a third party, revealing your '
            'business patterns to competitors.',
        suggestedCounterClause:
            'No usage data shall be shared with third parties without prior '
            'written consent; anonymisation must comply with ISO/IEC 29101.',
        evidenceVerified: false,
        matchConfidence: 0.88,
        matchedPage: 9,
      ),
      ClauseRisk(
        clauseText:
            'Provider shall use commercially reasonable efforts to maintain '
            '99% uptime, but provides no guarantee of uninterrupted service.',
        severity: 'Low',
        category: 'Service Availability',
        plainExplanation:
            '"Commercially reasonable efforts" is a weak standard — the vendor '
            'is not contractually obligated to meet any specific uptime number.',
        worstCaseScenario:
            'Service is down for two weeks. The vendor argues their efforts '
            'were "commercially reasonable" and owes you nothing.',
        suggestedCounterClause:
            'Provider guarantees 99.5% monthly uptime; failure to meet this '
            'entitles Customer to a service credit of 10% of monthly fees per '
            '1% below the threshold.',
        evidenceVerified: true,
        matchConfidence: 0.91,
        matchedPage: 2,
      ),
    ],
  );
}