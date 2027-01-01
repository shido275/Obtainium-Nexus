import 'package:obtainium/nexus/safety/safety_models.dart';

const String safetyTitleKey = 'safetyTitle';
const String safetyScanLinkKey = 'safetyScanLink';
const String safetyScanHintKey = 'safetyScanHint';
const String safetyTargetSystemKey = 'safetyTargetSystem';
const String safetyOsWindowsKey = 'safetyOsWindows';
const String safetyOsMacosKey = 'safetyOsMacos';
const String safetyOsLinuxKey = 'safetyOsLinux';
const String safetyOsAndroidKey = 'safetyOsAndroid';
const String safetyOsIosKey = 'safetyOsIos';
const String safetyScanningKey = 'safetyScanning';
const String safetyConsentNoticeKey = 'safetyConsentNotice';
const String safetyNoBypassNoticeKey = 'safetyNoBypassNotice';
const String safetyVtCommercialNoticeKey = 'safetyVtCommercialNotice';
const String safetyVtPrivacyNoticeKey = 'safetyVtPrivacyNotice';
const String safetyVtApiKeyKey = 'safetyVtApiKey';
const String safetyVtApiKeyHintKey = 'safetyVtApiKeyHint';
const String safetyUploadConsentTitleKey = 'safetyUploadConsentTitle';
const String safetyUploadConsentBodyKey = 'safetyUploadConsentBody';
const String safetyUploadAgreeKey = 'safetyUploadAgree';
const String safetyUploadDeclineKey = 'safetyUploadDecline';
const String safetyOverrideTitleKey = 'safetyOverrideTitle';
const String safetyOverrideBodyKey = 'safetyOverrideBody';
const String safetyOverrideConfirmKey = 'safetyOverrideConfirm';
const String safetyOverrideCancelKey = 'safetyOverrideCancel';
const String safetyKeepQuarantineKey = 'safetyKeepQuarantine';
const String safetyQuarantineKey = 'safetyQuarantine';
const String safetyBlocklistKey = 'safetyBlocklist';
const String safetyClearBlocklistKey = 'safetyClearBlocklist';
const String safetyVerdictPassKey = 'safetyVerdictPass';
const String safetyVerdictWarnKey = 'safetyVerdictWarn';
const String safetyVerdictBlockKey = 'safetyVerdictBlock';
const String safetyCleanIsNotProofKey = 'safetyCleanIsNotProof';
const String safetyWindowsSandboxNoteKey = 'safetyWindowsSandboxNote';
const String safetyWindowsSandboxRequirementsKey =
    'safetyWindowsSandboxRequirements';
const String safetyMacosVmNoteKey = 'safetyMacosVmNote';
const String safetyCloudSandboxTermsNoteKey = 'safetyCloudSandboxTermsNote';
const String safetyLinuxVmNoteKey = 'safetyLinuxVmNote';
const String safetyLinuxContainerWarningKey = 'safetyLinuxContainerWarning';
const String safetyMacosNeedsVmOrCloudKey = 'safetyMacosNeedsVmOrCloud';
const String safetyPhoneNoSandboxKey = 'safetyPhoneNoSandbox';
const String safetyNoLocalSandboxKey = 'safetyNoLocalSandbox';
const String safetyCloudSandboxNeedsConsentKey =
    'safetyCloudSandboxNeedsConsent';
const String safetyCloudSandboxConsentWarningKey =
    'safetyCloudSandboxConsentWarning';
const String safetySandboxRunManuallyKey = 'safetySandboxRunManually';
const String safetyLinkFinderNoticeKey = 'safetyLinkFinderNotice';

String targetOsTextKey(TargetOs os) => switch (os) {
  TargetOs.windows => safetyOsWindowsKey,
  TargetOs.macos => safetyOsMacosKey,
  TargetOs.linux => safetyOsLinuxKey,
  TargetOs.android => safetyOsAndroidKey,
  TargetOs.ios => safetyOsIosKey,
};

String safetyReasonTextKey(SafetyReason reason) => switch (reason) {
  SafetyReason.blocklisted => 'safetyReasonBlocklisted',
  SafetyReason.downloadFailed => 'safetyReasonDownloadFailed',
  SafetyReason.siteInvalidUrl => 'safetyReasonSiteInvalidUrl',
  SafetyReason.siteUnreachable => 'safetyReasonSiteUnreachable',
  SafetyReason.siteInsecure => 'safetyReasonSiteInsecure',
  SafetyReason.siteCertificateInvalid => 'safetyReasonSiteCertificateInvalid',
  SafetyReason.siteRobotsDisallowed => 'safetyReasonSiteRobotsDisallowed',
  SafetyReason.siteBotChallenge => 'safetyReasonSiteBotChallenge',
  SafetyReason.siteRedirectAd => 'safetyReasonSiteRedirectAd',
  SafetyReason.siteFakeWarning => 'safetyReasonSiteFakeWarning',
  SafetyReason.siteAutoDownload => 'safetyReasonSiteAutoDownload',
  SafetyReason.siteSafeBrowsingHit => 'safetyReasonSiteSafeBrowsingHit',
  SafetyReason.siteVtUrlMalicious => 'safetyReasonSiteVtUrlMalicious',
  SafetyReason.siteVtUrlSuspicious => 'safetyReasonSiteVtUrlSuspicious',
  SafetyReason.siteVtUrlUnknown => 'safetyReasonSiteVtUrlUnknown',
  SafetyReason.siteCrossDomainRedirect => 'safetyReasonSiteCrossDomainRedirect',
  SafetyReason.siteDomainAgeUnavailable =>
    'safetyReasonSiteDomainAgeUnavailable',
  SafetyReason.sitePopupSign => 'safetyReasonSitePopupSign',
  SafetyReason.siteHiddenFrameSign => 'safetyReasonSiteHiddenFrameSign',
  SafetyReason.siteCrossDomainLinks => 'safetyReasonSiteCrossDomainLinks',
  SafetyReason.siteScriptOnly => 'safetyReasonSiteScriptOnly',
  SafetyReason.siteYoungDomain => 'safetyReasonSiteYoungDomain',
  SafetyReason.siteMediumTrust => 'safetyReasonSiteMediumTrust',
  SafetyReason.siteLowTrust => 'safetyReasonSiteLowTrust',
  SafetyReason.noInstallerCandidate => 'safetyReasonNoInstallerCandidate',
  SafetyReason.vtNotChecked => 'safetyReasonVtNotChecked',
  SafetyReason.vtNoApiKey => 'safetyReasonVtNoApiKey',
  SafetyReason.vtAuthError => 'safetyReasonVtAuthError',
  SafetyReason.vtRateLimited => 'safetyReasonVtRateLimited',
  SafetyReason.vtError => 'safetyReasonVtError',
  SafetyReason.vtFileUnknown => 'safetyReasonVtFileUnknown',
  SafetyReason.vtUploadQueued => 'safetyReasonVtUploadQueued',
  SafetyReason.vtUploadDeclined => 'safetyReasonVtUploadDeclined',
  SafetyReason.vtFileSuspicious => 'safetyReasonVtFileSuspicious',
  SafetyReason.vtFileMalicious => 'safetyReasonVtFileMalicious',
  SafetyReason.isolatedNotAvailable => 'safetyReasonIsolatedNotAvailable',
  SafetyReason.isolatedPending => 'safetyReasonIsolatedPending',
  SafetyReason.isolatedSuspicious => 'safetyReasonIsolatedSuspicious',
  SafetyReason.isolatedUnknown => 'safetyReasonIsolatedUnknown',
  SafetyReason.isolatedFailed => 'safetyReasonIsolatedFailed',
  SafetyReason.isolatedMalicious => 'safetyReasonIsolatedMalicious',
  SafetyReason.signatureUnsigned => 'safetyReasonSignatureUnsigned',
  SafetyReason.signatureInvalid => 'safetyReasonSignatureInvalid',
  SafetyReason.signatureUnknown => 'safetyReasonSignatureUnknown',
  SafetyReason.signatureValid => 'safetyReasonSignatureValid',
};

String safetyVerdictTextKey(SafetyVerdict verdict) => switch (verdict) {
  SafetyVerdict.pass => safetyVerdictPassKey,
  SafetyVerdict.warn => safetyVerdictWarnKey,
  SafetyVerdict.block => safetyVerdictBlockKey,
};
