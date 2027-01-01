import 'package:obtainium/nexus/install/desktop_install_handoff.dart';
import 'package:obtainium/nexus/platform/contracts.dart';

class DesktopHandoffInstaller implements NexusInstaller {
  DesktopHandoffInstaller({DesktopInstallHandoff? handoff})
    : _handoff = handoff ?? DesktopInstallHandoff();

  final DesktopInstallHandoff _handoff;

  @override
  bool get supported => true;

  @override
  bool get canInstallSilently => false;

  @override
  Future<bool> installFiles(
    List<String> paths, {
    required String appId,
    Map<String, dynamic> options = const {},
  }) async {
    if (paths.isEmpty || options['confirmed'] != true) return false;
    final plan = _handoff.planForFile(paths.first);
    final result = await _handoff.executePlan(plan, confirmed: true);
    return result.succeeded;
  }

  @override
  Future<void> uninstall(String appId) async {
    throw UnsupportedError('Uninstall is managed by the host OS.');
  }
}
