import 'dart:io';
import 'dart:io' as io;

import 'package:archive/archive_io.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';
import 'package:simple_live_app/app/fork_version.dart';
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/requests/http_client.dart';
import 'package:url_launcher/url_launcher_string.dart';

/// 一次可用的更新
class UpdateInfo {
  final int build;
  final String tag;
  final String title;
  final String notes;
  final String windowsZipUrl;
  final String androidApkUrl;
  final String releasePageUrl;

  UpdateInfo({
    required this.build,
    required this.tag,
    required this.title,
    required this.notes,
    required this.windowsZipUrl,
    required this.androidApkUrl,
    required this.releasePageUrl,
  });
}

/// 自动更新（更新源：自己的 GitHub 仓库 Release）
class UpdateService extends GetxService {
  static UpdateService get instance => Get.find<UpdateService>();

  static const String _apiBase =
      "https://api.github.com/repos/$kForkRepoOwner/$kForkRepoName";

  /// 是否有新版本
  final RxBool hasUpdate = false.obs;

  /// 新版本信息
  final Rxn<UpdateInfo> latest = Rxn<UpdateInfo>();

  /// 检查中
  final RxBool checking = false.obs;

  /// 下载进度 0~1（-1 表示未在下载）
  final RxDouble progress = (-1.0).obs;

  /// 下载/安装状态文本
  final RxString status = "".obs;

  /// 启动时静默检查只提示一次
  bool _silentNotified = false;

  Future<void> init() async {
    // 启动后延迟静默检查（不阻塞启动）
    Future.delayed(const Duration(seconds: 8), () async {
      await checkForUpdate(silent: true);
      if (hasUpdate.value && !_silentNotified) {
        _silentNotified = true;
        SmartDialog.showToast(
          "发现新版本 ${latest.value?.tag ?? ""}，可在「我的 → 检查更新」中升级",
        );
      }
    });
  }

  String get currentVersionText => "1.11.7 (build $kForkBuild)";

  /// 检查更新
  Future<UpdateInfo?> checkForUpdate({bool silent = false}) async {
    if (checking.value) {
      return latest.value;
    }
    checking.value = true;
    try {
      var res = await HttpClient.instance.getJson(
        "$_apiBase/releases",
        queryParameters: {"per_page": 30},
        header: {
          "Accept": "application/vnd.github+json",
          "User-Agent": "SimpleLive-Desktop",
        },
      );
      if (res is! List) {
        if (!silent) {
          status.value = "检查失败：接口返回异常";
        }
        return null;
      }
      UpdateInfo? newest;
      for (var item in res) {
        if (item is! Map) {
          continue;
        }
        var tag = (item["tag_name"] ?? "").toString();
        if (!tag.startsWith(kForkTagPrefix)) {
          continue;
        }
        var build = int.tryParse(tag.substring(kForkTagPrefix.length)) ?? 0;
        if (build <= 0) {
          continue;
        }
        if (newest != null && build <= newest.build) {
          continue;
        }
        var assets = item["assets"];
        var zip = "";
        var apk = "";
        if (assets is List) {
          for (var a in assets) {
            var name = (a["name"] ?? "").toString();
            var url = (a["browser_download_url"] ?? "").toString();
            if (name.contains("windows") && name.endsWith(".zip")) {
              zip = url;
            }
            if (name.contains("arm64-v8a") && name.endsWith(".apk")) {
              apk = url;
            }
          }
        }
        newest = UpdateInfo(
          build: build,
          tag: tag,
          title: (item["name"] ?? tag).toString(),
          notes: (item["body"] ?? "").toString(),
          windowsZipUrl: zip,
          androidApkUrl: apk,
          releasePageUrl: (item["html_url"] ?? "").toString(),
        );
      }
      if (newest == null) {
        if (!silent) {
          status.value = "未找到可用的发布版本";
        }
        return null;
      }
      latest.value = newest;
      hasUpdate.value = newest.build > kForkBuild;
      if (!silent) {
        status.value = hasUpdate.value
            ? "发现新版本 ${newest.tag}"
            : "已是最新版本（build $kForkBuild）";
      }
      Log.d("检查更新: 当前=$kForkBuild 最新=${newest.build} 有更新=${hasUpdate.value}");
      return newest;
    } catch (e) {
      Log.logPrint("检查更新失败: $e");
      if (!silent) {
        status.value = "检查失败：$e";
      }
      return null;
    } finally {
      checking.value = false;
    }
  }

  /// 静默检查的结果（供启动时提示）
  bool get shouldNotifySilently => hasUpdate.value && !_silentNotified;

  void markSilentNotified() => _silentNotified = true;

  /// Windows：下载并自动替换安装（重启生效）
  Future<void> downloadAndInstallWindows() async {
    var info = latest.value;
    if (info == null || info.windowsZipUrl.isEmpty) {
      status.value = "没有可用的 Windows 更新包";
      return;
    }
    try {
      progress.value = 0;
      status.value = "正在下载…";
      var tempDir =
          Directory("${(await getTemporaryDirectory()).path}/simple_live_update");
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
      await tempDir.create(recursive: true);
      var zipPath = "${tempDir.path}/update.zip";
      await _download(info.windowsZipUrl, zipPath);

      status.value = "正在解压…";
      var extractDir = Directory("${tempDir.path}/extract");
      await extractDir.create(recursive: true);
      await _extractZip(zipPath, extractDir.path);

      // 外层包里通常还套一层同名 zip（portable 包）
      var appDir = await _resolveAppDir(extractDir);
      if (appDir == null) {
        status.value = "更新包结构异常";
        return;
      }

      status.value = "准备安装…";
      await _spawnUpdater(appDir, tempDir.path);
      status.value = "即将重启完成更新…";
      await Future.delayed(const Duration(milliseconds: 800));
      exit(0);
    } catch (e) {
      Log.logPrint("下载更新失败: $e");
      status.value = "更新失败：$e";
      progress.value = -1;
    }
  }

  Future<void> _download(String url, String savePath) async {
    var client = io.HttpClient();
    try {
      var req = await client.getUrl(Uri.parse(url));
      req.headers.set("User-Agent", "SimpleLive-Desktop");
      var resp = await req.close();
      var total = resp.contentLength;
      var file = File(savePath);
      var sink = file.openWrite();
      var received = 0;
      await for (var chunk in resp) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) {
          progress.value = received / total;
          status.value =
              "正在下载… ${(received / 1024 / 1024).toStringAsFixed(1)}MB / ${(total / 1024 / 1024).toStringAsFixed(1)}MB";
        }
      }
      await sink.close();
    } finally {
      client.close();
    }
  }

  Future<void> _extractZip(String zipPath, String outDir) async {
    var bytes = await File(zipPath).readAsBytes();
    var archive = ZipDecoder().decodeBytes(bytes);
    for (var file in archive) {
      var name = file.name;
      var outPath = "$outDir/$name";
      if (file.isFile) {
        var f = File(outPath);
        await f.create(recursive: true);
        await f.writeAsBytes(file.content as List<int>);
      } else {
        await Directory(outPath).create(recursive: true);
      }
    }
  }

  /// 找到真正的应用目录（含 simple_live_app.exe）
  Future<String?> _resolveAppDir(Directory root) async {
    // 1) 直接包含 exe
    if (await File("${root.path}/simple_live_app.exe").exists()) {
      return root.path;
    }
    // 2) 内层还有 zip
    await for (var entity in root.list(recursive: true)) {
      if (entity is File && entity.path.toLowerCase().endsWith(".zip")) {
        var innerDir = Directory("${root.path}/inner");
        await innerDir.create(recursive: true);
        await _extractZip(entity.path, innerDir.path);
        if (await File("${innerDir.path}/simple_live_app.exe").exists()) {
          return innerDir.path;
        }
        await for (var e2 in innerDir.list(recursive: true)) {
          if (e2 is File &&
              e2.path.toLowerCase().endsWith("simple_live_app.exe")) {
            return File(e2.path).parent.path;
          }
        }
      }
    }
    // 3) 递归找 exe
    await for (var entity in root.list(recursive: true)) {
      if (entity is File &&
          entity.path.toLowerCase().endsWith("simple_live_app.exe")) {
        return entity.parent.path;
      }
    }
    return null;
  }

  /// 生成并启动更新脚本：等待本进程退出 → 覆盖文件 → 重启
  Future<void> _spawnUpdater(String newFilesDir, String tempRoot) async {
    var exePath = Platform.resolvedExecutable;
    var appDir = File(exePath).parent.path;
    var currentPid = io.pid;
    var batPath = "$tempRoot/apply_update.bat";
    var content = '''
@echo off
chcp 65001 >nul
:wait
tasklist /FI "PID eq $currentPid" 2>nul | find "$currentPid" >nul
if not errorlevel 1 (
  timeout /t 1 /nobreak >nul
  goto wait
)
robocopy "$newFilesDir" "$appDir" /E /IS /IT /NFL /NDL /NJH /NJS /NP >nul
start "" "$exePath"
''';
    await File(batPath).writeAsString(content, flush: true);
    await Process.start(
      "cmd.exe",
      ["/c", batPath],
      mode: ProcessStartMode.detached,
      workingDirectory: tempRoot,
    );
  }

  /// Android/其它：打开 Release 页面手动下载
  Future<void> openReleasePage() async {
    var url = latest.value?.releasePageUrl ?? "";
    if (url.isEmpty) {
      url = "https://github.com/$kForkRepoOwner/$kForkRepoName/releases";
    }
    try {
      await launchUrlString(url, mode: LaunchMode.externalApplication);
    } catch (e) {
      Log.logPrint("打开下载页失败: $e");
    }
  }

  bool get isWindows => !kIsWeb && Platform.isWindows;
}
