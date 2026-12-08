import 'package:flutter/material.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/app/fork_version.dart';
import 'package:simple_live_app/services/update_service.dart';

/// 检查更新对话框
Future<void> showUpdateDialog() async {
  var service = UpdateService.instance;
  service.status.value = "";
  Get.dialog(
    AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.system_update_alt, size: 20),
          AppStyle.hGap8,
          Text("检查更新"),
        ],
      ),
      content: SizedBox(
        width: 460,
        child: Obx(() {
          var info = service.latest.value;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                "当前版本：1.11.7（build $kForkBuild）",
                style: Get.textTheme.bodySmall,
              ),
              AppStyle.vGap8,
              if (service.checking.value)
                const Row(
                  children: [
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(width: 8),
                    Text("正在检查…"),
                  ],
                )
              else if (service.hasUpdate.value && info != null) ...[
                Text(
                  "发现新版本：${info.tag}",
                  style: TextStyle(
                    color: Get.theme.colorScheme.primary,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                AppStyle.vGap8,
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220),
                  child: SingleChildScrollView(
                    child: Text(
                      info.notes.isEmpty ? "（无更新说明）" : info.notes,
                      style: const TextStyle(fontSize: 12, height: 1.5),
                    ),
                  ),
                ),
                if (service.progress.value >= 0) ...[
                  AppStyle.vGap12,
                  LinearProgressIndicator(value: service.progress.value),
                  AppStyle.vGap4,
                  Text(
                    service.status.value,
                    style: const TextStyle(fontSize: 11),
                  ),
                ],
              ] else if (service.status.value.isNotEmpty)
                Text(service.status.value),
            ],
          );
        }),
      ),
      actions: [
        TextButton(
          onPressed: () => Get.back(),
          child: const Text("关闭"),
        ),
        TextButton(
          onPressed: () async {
            await service.checkForUpdate();
          },
          child: const Text("重新检查"),
        ),
        Obx(() {
          if (!service.hasUpdate.value) {
            return const SizedBox.shrink();
          }
          if (service.isWindows) {
            return FilledButton(
              onPressed: service.progress.value >= 0
                  ? null
                  : () async {
                      SmartDialog.showToast("开始下载更新，完成后会自动重启");
                      await service.downloadAndInstallWindows();
                    },
              child: const Text("下载并安装"),
            );
          }
          return FilledButton(
            onPressed: () => service.openReleasePage(),
            child: const Text("打开下载页"),
          );
        }),
      ],
    ),
  );
}
