import 'package:obtainium/nexus/safety/cloud_sandbox.dart';
import 'package:obtainium/nexus/safety/safety_models.dart';
import 'package:obtainium/nexus/safety/safety_text_keys.dart';

enum IsolatedCheckEngine {
  windowsSandbox,
  linuxVm,
  linuxContainer,
  macosVm,
  cloudSandbox,
  none,
}

class IsolatedCheckPlan {
  final IsolatedCheckEngine engine;
  final bool available;
  final bool localSandbox;
  final bool sharesHostKernel;
  final bool networkEnabled;
  final bool clipboardEnabled;
  final bool hostWritableMounts;
  final bool requiresConsent;
  final String? reasonKey;
  final String? warningKey;
  final String? wsbContent;
  final List<String> command;
  final List<String> notesKeys;

  const IsolatedCheckPlan({
    required this.engine,
    required this.available,
    this.localSandbox = false,
    this.sharesHostKernel = false,
    this.networkEnabled = false,
    this.clipboardEnabled = false,
    this.hostWritableMounts = false,
    this.requiresConsent = false,
    this.reasonKey,
    this.warningKey,
    this.wsbContent,
    this.command = const [],
    this.notesKeys = const [],
  });
}

String _escapeXml(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

String buildWindowsSandboxConfig({
  required String hostFolderPath,
  bool readOnly = true,
}) {
  return '''<Configuration>
  <Networking>Disable</Networking>
  <ClipboardRedirection>Disable</ClipboardRedirection>
  <MappedFolders>
    <MappedFolder>
      <HostFolder>${_escapeXml(hostFolderPath)}</HostFolder>
      <SandboxFolder>C:\\Users\\WDAGUtilityAccount\\Desktop\\sample</SandboxFolder>
      <ReadOnly>${readOnly ? 'true' : 'false'}</ReadOnly>
    </MappedFolder>
  </MappedFolders>
</Configuration>''';
}

String _parentFolder(String filePath) {
  if (filePath.isEmpty) return '';
  final index = filePath.lastIndexOf(RegExp(r'[/\\]'));
  if (index < 0) return '';
  if (index == 0) return filePath.substring(0, 1);
  return filePath.substring(0, index);
}

IsolatedCheckPlan _localPlan({
  required TargetOs os,
  required String filePath,
  required bool windowsSandboxAvailable,
  required bool linuxKvmAvailable,
  required String? linuxVmImagePath,
  required bool linuxContainerAvailable,
  required String? macosVmPath,
}) {
  final sampleFolder = _parentFolder(filePath);
  switch (os) {
    case TargetOs.windows:
      if (windowsSandboxAvailable) {
        return IsolatedCheckPlan(
          engine: IsolatedCheckEngine.windowsSandbox,
          available: true,
          localSandbox: true,
          wsbContent: buildWindowsSandboxConfig(hostFolderPath: sampleFolder),
          notesKeys: const [
            safetyWindowsSandboxNoteKey,
            safetySandboxRunManuallyKey,
          ],
        );
      }
      return const IsolatedCheckPlan(
        engine: IsolatedCheckEngine.windowsSandbox,
        available: false,
        reasonKey: safetyNoLocalSandboxKey,
        notesKeys: [safetyWindowsSandboxRequirementsKey],
      );
    case TargetOs.linux:
      final image = linuxVmImagePath?.trim() ?? '';
      if (linuxKvmAvailable && image.isNotEmpty) {
        final command = <String>[
          'qemu-system-x86_64',
          '-enable-kvm',
          '-m',
          '4096',
          '-smp',
          '2',
          '-snapshot',
          '-no-reboot',
          '-nic',
          'none',
          '-display',
          'gtk',
          '-drive',
          'file=$image,format=qcow2,if=virtio',
          if (sampleFolder.isNotEmpty) ...[
            '-drive',
            'file=fat:ro:$sampleFolder,format=raw,if=virtio',
          ],
        ];
        return IsolatedCheckPlan(
          engine: IsolatedCheckEngine.linuxVm,
          available: true,
          localSandbox: true,
          command: command,
          notesKeys: const [safetyLinuxVmNoteKey, safetySandboxRunManuallyKey],
        );
      }
      if (linuxContainerAvailable) {
        final command = <String>[
          'docker',
          'run',
          '--rm',
          '--network',
          'none',
          '--read-only',
          '--cap-drop',
          'ALL',
          '--security-opt',
          'no-new-privileges',
          '--tmpfs',
          '/tmp:rw,noexec,nosuid,size=256m',
          if (sampleFolder.isNotEmpty) ...['-v', '$sampleFolder:/sample:ro'],
          '--workdir',
          '/sample',
          'ubuntu:24.04',
          '/bin/sh',
          '-c',
          'ls -la /sample',
        ];
        return IsolatedCheckPlan(
          engine: IsolatedCheckEngine.linuxContainer,
          available: true,
          localSandbox: true,
          sharesHostKernel: true,
          command: command,
          warningKey: safetyLinuxContainerWarningKey,
          notesKeys: const [safetySandboxRunManuallyKey],
        );
      }
      return const IsolatedCheckPlan(
        engine: IsolatedCheckEngine.linuxVm,
        available: false,
        reasonKey: safetyNoLocalSandboxKey,
        notesKeys: [safetyLinuxVmNoteKey],
      );
    case TargetOs.macos:
      if ((macosVmPath?.trim() ?? '').isNotEmpty) {
        return const IsolatedCheckPlan(
          engine: IsolatedCheckEngine.macosVm,
          available: true,
          localSandbox: true,
          notesKeys: [safetyMacosVmNoteKey, safetySandboxRunManuallyKey],
        );
      }
      return const IsolatedCheckPlan(
        engine: IsolatedCheckEngine.macosVm,
        available: false,
        reasonKey: safetyMacosNeedsVmOrCloudKey,
        notesKeys: [safetyMacosNeedsVmOrCloudKey],
      );
    case TargetOs.android:
    case TargetOs.ios:
      return const IsolatedCheckPlan(
        engine: IsolatedCheckEngine.none,
        available: false,
        reasonKey: safetyPhoneNoSandboxKey,
      );
  }
}

IsolatedCheckPlan buildIsolatedCheckPlan({
  required TargetOs os,
  required String filePath,
  bool windowsSandboxAvailable = false,
  bool linuxKvmAvailable = false,
  String? linuxVmImagePath,
  bool linuxContainerAvailable = false,
  String? macosVmPath,
  String? cloudSandboxProviderId,
  bool cloudSandboxConsentGranted = false,
}) {
  final local = _localPlan(
    os: os,
    filePath: filePath,
    windowsSandboxAvailable: windowsSandboxAvailable,
    linuxKvmAvailable: linuxKvmAvailable,
    linuxVmImagePath: linuxVmImagePath,
    linuxContainerAvailable: linuxContainerAvailable,
    macosVmPath: macosVmPath,
  );
  if (local.available) return local;
  final providerId = cloudSandboxProviderId?.trim() ?? '';
  if (providerId.isNotEmpty) {
    if (cloudSandboxConsentGranted) {
      return const IsolatedCheckPlan(
        engine: IsolatedCheckEngine.cloudSandbox,
        available: true,
        localSandbox: false,
        requiresConsent: true,
        warningKey: safetyCloudSandboxConsentWarningKey,
        notesKeys: [safetyCloudSandboxTermsNoteKey],
      );
    }
    return IsolatedCheckPlan(
      engine: IsolatedCheckEngine.cloudSandbox,
      available: false,
      localSandbox: false,
      requiresConsent: true,
      reasonKey: safetyCloudSandboxNeedsConsentKey,
      notesKeys: local.notesKeys,
    );
  }
  return local;
}

IsolatedCheckResult isolatedResultFromCloud(CloudSandboxResult result) {
  switch (result.status) {
    case CloudSandboxJobStatus.pending:
    case CloudSandboxJobStatus.running:
      return IsolatedCheckResult(
        outcome: IsolatedOutcome.pending,
        summary: result.summary,
      );
    case CloudSandboxJobStatus.failed:
      return IsolatedCheckResult(
        outcome: IsolatedOutcome.failed,
        summary: result.summary,
      );
    case CloudSandboxJobStatus.completed:
      final outcome = switch (result.verdict) {
        CloudSandboxVerdict.clean => IsolatedOutcome.clean,
        CloudSandboxVerdict.suspicious => IsolatedOutcome.suspicious,
        CloudSandboxVerdict.malicious => IsolatedOutcome.malicious,
        CloudSandboxVerdict.unknown => IsolatedOutcome.unknown,
      };
      return IsolatedCheckResult(outcome: outcome, summary: result.summary);
  }
}
