import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/safety/cloud_sandbox.dart';
import 'package:obtainium/nexus/safety/isolated_check.dart';
import 'package:obtainium/nexus/safety/safety_models.dart';
import 'package:obtainium/nexus/safety/safety_text_keys.dart';

void main() {
  const samplePath = '/tmp/nexus quarantine/Tool Setup 1.0 & Co.exe';

  group('Windows Sandbox config', () {
    test('turns networking and clipboard off and maps read-only', () {
      final config = buildWindowsSandboxConfig(
        hostFolderPath: r'C:\Users\Alice & Bob\Sandbox',
      );
      expect(config, contains('<Networking>Disable</Networking>'));
      expect(
        config,
        contains('<ClipboardRedirection>Disable</ClipboardRedirection>'),
      );
      expect(
        config,
        contains(r'<HostFolder>C:\Users\Alice &amp; Bob\Sandbox</HostFolder>'),
      );
      expect(
        config,
        contains(
          r'<SandboxFolder>C:\Users\WDAGUtilityAccount\Desktop\sample</SandboxFolder>',
        ),
      );
      expect(config, contains('<ReadOnly>true</ReadOnly>'));
    });

    test('builds an available Windows plan with a wsb config', () {
      final plan = buildIsolatedCheckPlan(
        os: TargetOs.windows,
        filePath: r'C:\Quarantine\Tool.exe',
        windowsSandboxAvailable: true,
      );
      expect(plan.engine, IsolatedCheckEngine.windowsSandbox);
      expect(plan.available, isTrue);
      expect(plan.localSandbox, isTrue);
      expect(plan.networkEnabled, isFalse);
      expect(plan.clipboardEnabled, isFalse);
      expect(plan.hostWritableMounts, isFalse);
      expect(plan.wsbContent, contains('<ReadOnly>true</ReadOnly>'));
      expect(plan.wsbContent, contains(r'C:\Quarantine'));
      expect(plan.notesKeys, contains(safetySandboxRunManuallyKey));
    });

    test('reports unavailable Windows Sandbox with requirements note', () {
      final plan = buildIsolatedCheckPlan(
        os: TargetOs.windows,
        filePath: r'C:\Quarantine\Tool.exe',
      );
      expect(plan.engine, IsolatedCheckEngine.windowsSandbox);
      expect(plan.available, isFalse);
      expect(plan.reasonKey, safetyNoLocalSandboxKey);
      expect(plan.notesKeys, contains(safetyWindowsSandboxRequirementsKey));
      expect(plan.wsbContent, isNull);
    });
  });

  group('Linux plans', () {
    test('prefers a KVM VM with snapshot, no network and read-only share', () {
      final plan = buildIsolatedCheckPlan(
        os: TargetOs.linux,
        filePath: samplePath,
        linuxKvmAvailable: true,
        linuxVmImagePath: '/images/clean.qcow2',
      );
      expect(plan.engine, IsolatedCheckEngine.linuxVm);
      expect(plan.available, isTrue);
      expect(plan.sharesHostKernel, isFalse);
      expect(plan.networkEnabled, isFalse);
      expect(plan.hostWritableMounts, isFalse);
      expect(plan.command.first, 'qemu-system-x86_64');
      expect(plan.command, contains('-enable-kvm'));
      expect(plan.command, contains('-snapshot'));
      expect(plan.command, contains('none'));
      expect(
        plan.command,
        contains('file=fat:ro:/tmp/nexus quarantine,format=raw,if=virtio'),
      );
      expect(plan.notesKeys, contains(safetyLinuxVmNoteKey));
    });

    test('falls back to a weaker container plan when KVM is unavailable', () {
      final plan = buildIsolatedCheckPlan(
        os: TargetOs.linux,
        filePath: samplePath,
        linuxContainerAvailable: true,
      );
      expect(plan.engine, IsolatedCheckEngine.linuxContainer);
      expect(plan.available, isTrue);
      expect(plan.sharesHostKernel, isTrue);
      expect(plan.warningKey, safetyLinuxContainerWarningKey);
      expect(plan.command, contains('--network'));
      expect(plan.command, contains('none'));
      expect(plan.command, contains('--read-only'));
      expect(plan.command, contains('/tmp/nexus quarantine:/sample:ro'));
    });

    test('reports unavailable when neither VM nor container is present', () {
      final plan = buildIsolatedCheckPlan(
        os: TargetOs.linux,
        filePath: samplePath,
      );
      expect(plan.engine, IsolatedCheckEngine.linuxVm);
      expect(plan.available, isFalse);
      expect(plan.reasonKey, safetyNoLocalSandboxKey);
    });
  });

  group('macOS and phones', () {
    test('macOS needs a VM or cloud sandbox', () {
      final unavailable = buildIsolatedCheckPlan(
        os: TargetOs.macos,
        filePath: samplePath,
      );
      expect(unavailable.engine, IsolatedCheckEngine.macosVm);
      expect(unavailable.available, isFalse);
      expect(unavailable.reasonKey, safetyMacosNeedsVmOrCloudKey);
      final vm = buildIsolatedCheckPlan(
        os: TargetOs.macos,
        filePath: samplePath,
        macosVmPath: '/vms/macos.qcow2',
      );
      expect(vm.engine, IsolatedCheckEngine.macosVm);
      expect(vm.available, isTrue);
      expect(vm.localSandbox, isTrue);
    });

    test('phones have no local sandbox for desktop installers', () {
      for (final os in [TargetOs.android, TargetOs.ios]) {
        final plan = buildIsolatedCheckPlan(os: os, filePath: samplePath);
        expect(plan.engine, IsolatedCheckEngine.none);
        expect(plan.available, isFalse);
        expect(plan.localSandbox, isFalse);
        expect(plan.reasonKey, safetyPhoneNoSandboxKey);
      }
    });
  });

  group('cloud sandbox', () {
    test(
      'requires explicit consent and only replaces missing local checks',
      () {
        final noConsent = buildIsolatedCheckPlan(
          os: TargetOs.windows,
          filePath: samplePath,
          cloudSandboxProviderId: 'example-cloud',
        );
        expect(noConsent.engine, IsolatedCheckEngine.cloudSandbox);
        expect(noConsent.available, isFalse);
        expect(noConsent.requiresConsent, isTrue);
        expect(noConsent.reasonKey, safetyCloudSandboxNeedsConsentKey);
        final consent = buildIsolatedCheckPlan(
          os: TargetOs.android,
          filePath: samplePath,
          cloudSandboxProviderId: 'example-cloud',
          cloudSandboxConsentGranted: true,
        );
        expect(consent.engine, IsolatedCheckEngine.cloudSandbox);
        expect(consent.available, isTrue);
        expect(consent.requiresConsent, isTrue);
        expect(consent.warningKey, safetyCloudSandboxConsentWarningKey);
        expect(consent.notesKeys, contains(safetyCloudSandboxTermsNoteKey));
        final local = buildIsolatedCheckPlan(
          os: TargetOs.windows,
          filePath: samplePath,
          windowsSandboxAvailable: true,
          cloudSandboxProviderId: 'example-cloud',
          cloudSandboxConsentGranted: true,
        );
        expect(local.engine, IsolatedCheckEngine.windowsSandbox);
      },
    );

    test('maps cloud results to isolated check outcomes', () {
      IsolatedCheckResult convert(
        CloudSandboxJobStatus status,
        CloudSandboxVerdict verdict,
      ) => isolatedResultFromCloud(
        CloudSandboxResult(status: status, verdict: verdict, summary: 'note'),
      );
      expect(
        convert(
          CloudSandboxJobStatus.pending,
          CloudSandboxVerdict.unknown,
        ).outcome,
        IsolatedOutcome.pending,
      );
      expect(
        convert(
          CloudSandboxJobStatus.running,
          CloudSandboxVerdict.unknown,
        ).outcome,
        IsolatedOutcome.pending,
      );
      expect(
        convert(
          CloudSandboxJobStatus.completed,
          CloudSandboxVerdict.clean,
        ).outcome,
        IsolatedOutcome.clean,
      );
      expect(
        convert(
          CloudSandboxJobStatus.completed,
          CloudSandboxVerdict.malicious,
        ).outcome,
        IsolatedOutcome.malicious,
      );
      expect(
        convert(
          CloudSandboxJobStatus.completed,
          CloudSandboxVerdict.suspicious,
        ).outcome,
        IsolatedOutcome.suspicious,
      );
      expect(
        convert(
          CloudSandboxJobStatus.failed,
          CloudSandboxVerdict.unknown,
        ).outcome,
        IsolatedOutcome.failed,
      );
      final result = convert(
        CloudSandboxJobStatus.completed,
        CloudSandboxVerdict.clean,
      );
      expect(result.summary, 'note');
    });

    test('unconfigured provider fails instead of pretending to run', () async {
      const provider = UnconfiguredCloudSandboxProvider();
      expect(provider.requiresConsent, isTrue);
      await expectLater(
        provider.submit('/tmp/x', sha256: 'abc'),
        throwsA(isA<CloudSandboxNotConfiguredException>()),
      );
    });
  });
}
