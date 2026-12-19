// =============================================================================
// VISTARA CONTRACT REPORT DATA MODELS
// =============================================================================
//
// All fromJson constructors use null-safe defaults so reports saved to
// SharedPreferences before any schema update continue to parse without errors.
// =============================================================================

// =============================================================================
// BOUNDING BOX
// =============================================================================

class BoundingBox {
  final int page;
  final double x0;
  final double top;
  final double x1;
  final double bottom;
  final double pageWidth;
  final double pageHeight;

  BoundingBox({
    required this.page,
    required this.x0,
    required this.top,
    required this.x1,
    required this.bottom,
    required this.pageWidth,
    required this.pageHeight,
  });

  factory BoundingBox.fromJson(Map<String, dynamic> json) {
    return BoundingBox(
      page: (json['page'] as num?)?.toInt() ?? 1,
      x0: (json['x0'] as num?)?.toDouble() ?? 0.0,
      top: (json['top'] as num?)?.toDouble() ?? 0.0,
      x1: (json['x1'] as num?)?.toDouble() ?? 0.0,
      bottom: (json['bottom'] as num?)?.toDouble() ?? 0.0,
      pageWidth: (json['page_width'] as num?)?.toDouble() ?? 595.0,
      pageHeight: (json['page_height'] as num?)?.toDouble() ?? 842.0,
    );
  }

  Map<String, dynamic> toJson() => {
        'page': page,
        'x0': x0,
        'top': top,
        'x1': x1,
        'bottom': bottom,
        'page_width': pageWidth,
        'page_height': pageHeight,
      };
}

// =============================================================================
// PRIVACY AUDIT
// =============================================================================

/// Per-type count of PII items masked before the contract was sent to the AI.
class PrivacyAudit {
  /// Total number of sensitive identifiers redacted.
  final int totalRedacted;

  /// Per-category counts, e.g. {"PHONE": 2, "PAN_CARD": 1}.
  final Map<String, int> breakdown;

  const PrivacyAudit({
    this.totalRedacted = 0,
    this.breakdown = const {},
  });

  factory PrivacyAudit.fromJson(Map<String, dynamic> json) {
    final rawBreakdown = json['breakdown'];
    final Map<String, int> breakdown = {};
    if (rawBreakdown is Map) {
      rawBreakdown.forEach((k, v) {
        breakdown[k.toString()] = (v as num?)?.toInt() ?? 0;
      });
    }
    return PrivacyAudit(
      totalRedacted: (json['total_redacted'] as num?)?.toInt() ?? 0,
      breakdown: breakdown,
    );
  }

  Map<String, dynamic> toJson() => {
        'total_redacted': totalRedacted,
        'breakdown': breakdown,
      };

  /// True when at least one item was masked.
  bool get hasRedactions => totalRedacted > 0;
}

// =============================================================================
// REDACTION SUMMARY
// =============================================================================

class RedactionSummary {
  final int redactedCount;
  final List<String> redactedTypes;
  final String sanitizedPreview;
  final List<BoundingBox> piiBoxes;

  /// Structured breakdown of masked PII for the Privacy Shield UI.
  final PrivacyAudit privacyAudit;

  RedactionSummary({
    this.redactedCount = 0,
    this.redactedTypes = const [],
    this.sanitizedPreview = '',
    this.piiBoxes = const [],
    PrivacyAudit? privacyAudit,
  }) : privacyAudit = privacyAudit ?? const PrivacyAudit();

  factory RedactionSummary.fromJson(Map<String, dynamic> json) {
    final rawTypes = json['redacted_types'];
    final rawBoxes = json['pii_boxes'];
    final rawAudit = json['privacy_audit'];

    return RedactionSummary(
      redactedCount: (json['redacted_count'] as num?)?.toInt() ?? 0,
      redactedTypes: rawTypes is List
          ? rawTypes.map((e) => e.toString()).toList()
          : const [],
      sanitizedPreview: json['sanitized_preview']?.toString() ?? '',
      piiBoxes: rawBoxes is List
          ? rawBoxes
              .whereType<Map>()
              .map((box) => BoundingBox.fromJson(Map<String, dynamic>.from(box)))
              .toList()
          : const <BoundingBox>[],
      privacyAudit: rawAudit is Map
          ? PrivacyAudit.fromJson(Map<String, dynamic>.from(rawAudit))
          // Backward compat: older saved reports had no privacy_audit key —
          // synthesise a minimal one from redacted_count + redacted_types.
          : PrivacyAudit(
              totalRedacted: (json['redacted_count'] as num?)?.toInt() ?? 0,
              breakdown: {},
            ),
    );
  }

  Map<String, dynamic> toJson() => {
        'redacted_count': redactedCount,
        'redacted_types': redactedTypes,
        'sanitized_preview': sanitizedPreview,
        'pii_boxes': piiBoxes.map((b) => b.toJson()).toList(),
        'privacy_audit': privacyAudit.toJson(),
      };
}

// =============================================================================
// KEY DATE / OBLIGATION
// =============================================================================

/// A single key date or obligation extracted from the contract.
class KeyDateObligation {
  /// The date, deadline, or period (e.g. "30 days before renewal").
  final String dateOrPeriod;

  /// What must happen by that date (e.g. "Written notice of termination required").
  final String obligation;

  const KeyDateObligation({
    required this.dateOrPeriod,
    required this.obligation,
  });

  factory KeyDateObligation.fromJson(Map<String, dynamic> json) {
    return KeyDateObligation(
      dateOrPeriod: json['date_or_period']?.toString() ?? '',
      obligation: json['obligation']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'date_or_period': dateOrPeriod,
        'obligation': obligation,
      };
}

// =============================================================================
// CLAUSE RISK
// =============================================================================

class ClauseRisk {
  final String clauseText;
  final String severity;
  final String category;
  final String plainExplanation;
  final String worstCaseScenario;

  /// AI-suggested safer alternative wording for negotiation.
  /// Empty string when not applicable (Low severity or not provided).
  final String suggestedCounterClause;

  // Evidence and spatial grounding fields (populated by backend verification)
  final bool evidenceVerified;
  final double matchConfidence;
  final int? matchedPage;
  final List<BoundingBox> boundingBoxes;

  ClauseRisk({
    required this.clauseText,
    required this.severity,
    required this.category,
    required this.plainExplanation,
    required this.worstCaseScenario,
    this.suggestedCounterClause = '',
    this.evidenceVerified = false,
    this.matchConfidence = 0.0,
    this.matchedPage,
    this.boundingBoxes = const [],
  });

  /// Whether a counter-clause suggestion is available for this risk.
  bool get hasCounterClause =>
      suggestedCounterClause.trim().isNotEmpty;

  factory ClauseRisk.fromJson(Map<String, dynamic> json) {
    final rawBoxes = json['bounding_boxes'];
    return ClauseRisk(
      clauseText: json['clause_text']?.toString() ?? '',
      severity: json['severity']?.toString() ?? 'Low',
      category: json['category']?.toString() ?? '',
      plainExplanation: json['plain_explanation']?.toString() ?? '',
      worstCaseScenario: json['worst_case_scenario']?.toString() ?? '',
      // Null-safe: older saved reports won't have this key
      suggestedCounterClause:
          json['suggested_counter_clause']?.toString() ?? '',
      evidenceVerified: json['evidence_verified'] == true,
      matchConfidence:
          (json['match_confidence'] as num?)?.toDouble() ?? 0.0,
      matchedPage: (json['matched_page'] as num?)?.toInt(),
      boundingBoxes: rawBoxes is List
          ? rawBoxes
              .whereType<Map>()
              .map((box) =>
                  BoundingBox.fromJson(Map<String, dynamic>.from(box)))
              .toList()
          : const <BoundingBox>[],
    );
  }

  Map<String, dynamic> toJson() => {
        'clause_text': clauseText,
        'severity': severity,
        'category': category,
        'plain_explanation': plainExplanation,
        'worst_case_scenario': worstCaseScenario,
        'suggested_counter_clause': suggestedCounterClause,
        'evidence_verified': evidenceVerified,
        'match_confidence': matchConfidence,
        'matched_page': matchedPage,
        'bounding_boxes': boundingBoxes.map((b) => b.toJson()).toList(),
      };
}

// =============================================================================
// CONTRACT REPORT
// =============================================================================

class ContractReport {
  final String filename;
  final int overallScore;
  final String riskLevel;
  final int highRiskCount;
  final int mediumRiskCount;
  final int lowRiskCount;
  final String extractionMethod;
  final RedactionSummary redactionSummary;

  /// Important dates, deadlines, and lock-in periods found in the contract.
  final List<KeyDateObligation> keyDatesAndObligations;

  /// Standard protections absent from the agreement.
  final List<String> missingProtections;

  final List<ClauseRisk> flaggedClauses;

  ContractReport({
    required this.filename,
    required this.overallScore,
    required this.riskLevel,
    required this.highRiskCount,
    required this.mediumRiskCount,
    required this.lowRiskCount,
    this.extractionMethod = 'native_pdf',
    RedactionSummary? redactionSummary,
    this.keyDatesAndObligations = const [],
    this.missingProtections = const [],
    required this.flaggedClauses,
  }) : redactionSummary = redactionSummary ?? RedactionSummary();

  factory ContractReport.fromJson(Map<String, dynamic> json) {
    final rawClauses = json['flagged_clauses'];
    final rawRedaction = json['redaction_summary'];
    final rawDates = json['key_dates_and_obligations'];
    final rawMissing = json['missing_protections'];

    return ContractReport(
      filename: json['filename']?.toString() ?? 'Unknown Contract',
      overallScore: (json['overall_score'] as num?)?.toInt() ?? 0,
      riskLevel: json['risk_level']?.toString() ?? 'Low',
      highRiskCount: (json['high_risk_count'] as num?)?.toInt() ?? 0,
      mediumRiskCount: (json['medium_risk_count'] as num?)?.toInt() ?? 0,
      lowRiskCount: (json['low_risk_count'] as num?)?.toInt() ?? 0,
      extractionMethod:
          json['extraction_method']?.toString() ?? 'native_pdf',
      redactionSummary: rawRedaction is Map
          ? RedactionSummary.fromJson(
              Map<String, dynamic>.from(rawRedaction))
          : RedactionSummary(),
      // Null-safe: older saved reports won't have these keys
      keyDatesAndObligations: rawDates is List
          ? rawDates
              .whereType<Map>()
              .map((d) => KeyDateObligation.fromJson(
                  Map<String, dynamic>.from(d)))
              .toList()
          : const <KeyDateObligation>[],
      missingProtections: rawMissing is List
          ? rawMissing.map((e) => e.toString()).toList()
          : const <String>[],
      flaggedClauses: rawClauses is List
          ? rawClauses
              .whereType<Map>()
              .map((c) =>
                  ClauseRisk.fromJson(Map<String, dynamic>.from(c)))
              .toList()
          : const <ClauseRisk>[],
    );
  }

  Map<String, dynamic> toJson() => {
        'filename': filename,
        'overall_score': overallScore,
        'risk_level': riskLevel,
        'high_risk_count': highRiskCount,
        'medium_risk_count': mediumRiskCount,
        'low_risk_count': lowRiskCount,
        'extraction_method': extractionMethod,
        'redaction_summary': redactionSummary.toJson(),
        'key_dates_and_obligations':
            keyDatesAndObligations.map((d) => d.toJson()).toList(),
        'missing_protections': missingProtections,
        'flagged_clauses': flaggedClauses.map((c) => c.toJson()).toList(),
      };
}
