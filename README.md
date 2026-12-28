<p align="center">
  <img src="assets/icon.png" width="96" alt="安小信课表应用图标">
</p>
<h1 align="center">安小信课表</h1>
<p align="center">安徽信息工程学院 · Android 8.0+</p>
<p align="center">
  <a href="https://github.com/JOKER-ux56/anxinclass-aiit/releases/latest"><strong>下载最新 APK</strong></a> ·
  <a href="CHANGELOG.md">更新日志</a> ·
  <a href="RELEASE.md">发布与签名说明</a>
</p>

安小信课表是面向**安徽信息工程学院**的 Android 课表与学习助手，基于开源项目 [NewClass](https://github.com/adnogpu/newclass) 改编。应用通过安小信的教务与门户接口提供课表、考试、成绩和学习待办等功能，不代表学校官方；第三方教务接口可能随学校系统调整而变化。

> 当前发布范围为 Android 8.0 及以上。上游项目的 iOS、Windows 发布包及尚未适配的校园服务不属于本仓库当前版本范围。

## 主要功能

- **今日课表与周课表**　查看今日课程、上下课倒计时、明日安排和完整周课表；支持手动添加课程或活动，调课、补课、停课，隐藏与恢复课程，以及导出周课表图片或学期 `.ics` 日历。
- **考试安排**　按学期查看期初、期中和期末考试的考试时间、考场和座位号；已确定场次的考试会显示在对应日期的周课表和今日安排中。支持手动刷新，每日自动检查受系统后台调度影响。
- **学期课表查询**　按北京时间判断当前学期，可按学年、上下学期和指定周次只读预览其他学期课表，不会覆盖当前课表与调课记录。
- **成绩与学习**　查询成绩；在「学习」页管理作业与待办、查看课程统计。
- **体育考勤**　在「作业与待办」页查看自主练习考勤任务，支持同步平台进度、只读镜像到待办、开启本地截止提醒；实际打卡仍在学校体育考勤平台完成。
- **教务登录**　支持安小信教务账号登录与课表同步；查询需要重新验证身份时优先在本机识别验证码，识别失败可改为手动输入。
- **个性化与备份**　支持自定义今日主页、调整课表偏好与学期存档、选择主题与背景、设置课表壁纸和猫咪小屋；提供设置备份与恢复、缓存管理、后台刷新诊断及脱敏诊断报告导出。
- **应用内更新**　仅从本仓库的版本化发行版读取更新，安装前校验版本号、文件大小、SHA-256、应用包名与签名。

## 安装与首次使用

1. 从 [最新发行版](https://github.com/JOKER-ux56/anxinclass-aiit/releases/latest) 下载安小信课表 APK 并安装。
2. 打开应用，填写本人的安小信教务账号和密码。
3. 首次进入后按提示同步课表；如果周次与学校校历不一致，在「设置 → 开学日期」中调整。
4. 需要更新时打开「设置 → 应用更新」检查即可，正式版只接受与本软件发布签名一致的更新包。

> **签名变更提醒：** 本仓库从 1.10.4 起使用独立的 Android 正式发布签名。如果手机上安装过此前使用调试签名或上游 NewClass 签名的版本，需要先卸载旧版，再安装来自本仓库的正式包；卸载前请先确认必要数据已自行备份。

## 隐私与数据

- 本仓库正式发布包使用 `NEWCLASS_USAGE=false` 构建，不启用上游的使用统计上报；应用不含广告。
- 教务账号、密码及登录凭据使用系统安全存储。课表、成绩、考试等查询请求直接发送到安小信教务或门户系统。
- 体育考勤同步仅以只读方式访问学校体育考勤平台，不调用签到、上传或跑步记录写接口；同步结果按账号保存在本机。
- 验证码图片仅在本机处理，不上传到第三方识别服务。
- 应用更新仅请求本仓库 [anxinclass-aiit](https://github.com/JOKER-ux56/anxinclass-aiit) 的 GitHub Release；远程公告读取同一仓库根目录的 [announcements.json](announcements.json)，只发送普通 HTTPS GET，不上传任何账号、设备或课表数据。

请避免在公开 Issue、截图或日志中暴露真实账号、密码、学号及其他个人敏感信息。

## 从源码构建

需要 Flutter 3.50.1、JDK 17 和 Android SDK 36。

```bash
flutter pub get
flutter build apk --release --no-pub \
  --dart-define=NEWCLASS_USAGE=false \
  --dart-define=ANXIN_UPDATE_REPOSITORY=JOKER-ux56/anxinclass-aiit
```

正式发行包由 [Android Release 工作流](.github/workflows/android-release.yml) 在 GitHub Actions 中使用仓库 Secrets 配置的发布密钥构建、签名，并上传到该版本对应的独立 GitHub Release（同时标记为 Latest）。本地未配置正式签名时构建的包仅适合调试，不能作为正式更新包。具体签名与发布流程见 [RELEASE.md](RELEASE.md)。

## 发布应用公告

2.10.2 起支持免费的远程文本公告，不需要额外服务器、Firebase 或厂商推送账号。编辑仓库根目录的 [announcements.json](announcements.json) 并提交到 `main` 分支即可，已安装 2.10.2 的设备会在下次启动、回到前台或 Android 后台刷新时读到。

```json
{
  "schema": 1,
  "announcements": [
    {
      "id": "2026-12-28-manual-upgrade",
      "title": "请升级到新版",
      "body": "当前安装包较旧，请打开应用内更新或手动安装新版。",
      "important": true,
      "publishedAt": "2026-12-28T08:00:00Z",
      "expiresAt": "2027-01-31T00:00:00Z",
      "minVersionCode": 21002,
      "maxVersionCode": 21002
    }
  ]
}
```

- `id` 必填且只能包含字母、数字、点、下划线和短横线；同一公告不要复用编号，修改内容时请换新 `id`。`title` 最多 60 字，`body` 最多 600 字，`publishedAt` 为必填 ISO 8601 时间。
- `expiresAt`、`minVersionCode`、`maxVersionCode` 可选；版本范围用于只提醒指定构建号，`important: true` 的公告优先展示。应用每次只弹一条，优先展示重要公告，其次展示发布时间最新的公告，已展示的编号最多记忆 128 条。
- 公告是纯文本，只读固定仓库地址；如需使用自建 HTTPS 静态接口，可在构建时加 `--dart-define=ANXIN_ANNOUNCEMENT_URL=https://example.com/announcements.json`，文档结构相同。Android 后台轮询复用现有 3 小时周期刷新，系统省电策略可能延后；前台启动或回到应用会立即检查。没有通知权限时只在前台弹窗。

## 上游与许可证

- 本项目基于 [adnogpu/newclass](https://github.com/adnogpu/newclass) 改编，遵循 [MIT License](LICENSE)。NewClass 原作者及上游贡献者的版权归其各自权利人所有。
- 本地验证码识别使用 [ddddocr 模型](third_party/ddddocr-LICENSE) 与 [ONNX Runtime](https://github.com/microsoft/onnxruntime)。
- 「安小信课表」是针对安徽信息工程学院的社区适配版本，与安徽信息工程学院及 NewClass 上游官方没有隶属关系。
