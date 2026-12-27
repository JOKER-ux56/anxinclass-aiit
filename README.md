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
- **教务登录**　支持安小信教务账号登录与课表同步；查询需要重新验证身份时优先在本机识别验证码，识别失败可改为手动输入。
- **个性化与备份**　支持自定义今日主页、调整课表偏好与学期存档、选择主题与背景、设置课表壁纸和猫咪小屋；提供设置备份与恢复、缓存管理、后台刷新诊断及脱敏诊断报告导出。
- **应用内更新**　仅从本仓库的 `latest` 发行版读取更新，安装前校验版本号、文件大小、SHA-256、应用包名与签名。

## 安装与首次使用

1. 从 [最新发行版](https://github.com/JOKER-ux56/anxinclass-aiit/releases/latest) 下载安小信课表 APK 并安装。
2. 打开应用，填写本人的安小信教务账号和密码。
3. 首次进入后按提示同步课表；如果周次与学校校历不一致，在「设置 → 开学日期」中调整。
4. 需要更新时打开「设置 → 应用更新」检查即可，正式版只接受与本软件发布签名一致的更新包。

> **签名变更提醒：** 本仓库从 1.10.4 起使用独立的 Android 正式发布签名。如果手机上安装过此前使用调试签名或上游 NewClass 签名的版本，需要先卸载旧版，再安装来自本仓库的正式包；卸载前请先确认必要数据已自行备份。

## 隐私与数据

- 本仓库正式发布包使用 `NEWCLASS_USAGE=false` 构建，不启用上游的使用统计上报；应用不含广告。
- 教务账号、密码及登录凭据使用系统安全存储。课表、成绩、考试等查询请求直接发送到安小信教务或门户系统。
- 验证码图片仅在本机处理，不上传到第三方识别服务。
- 应用更新仅请求本仓库 [anxinclass-aiit](https://github.com/JOKER-ux56/anxinclass-aiit) 的 GitHub Release，不上传教务凭据。

请避免在公开 Issue、截图或日志中暴露真实账号、密码、学号及其他个人敏感信息。

## 从源码构建

需要 Flutter 3.50.1、JDK 17 和 Android SDK 36。

```bash
flutter pub get
flutter build apk --release --no-pub \
  --dart-define=NEWCLASS_USAGE=false \
  --dart-define=ANXIN_UPDATE_REPOSITORY=JOKER-ux56/anxinclass-aiit
```

正式发行包由 [Android Release 工作流](.github/workflows/android-release.yml) 在 GitHub Actions 中使用仓库 Secrets 配置的发布密钥构建、签名并上传到 `latest` 发行版。本地未配置正式签名时构建的包仅适合调试，不能作为正式更新包。具体签名与发布流程见 [RELEASE.md](RELEASE.md)。

## 上游与许可证

- 本项目基于 [adnogpu/newclass](https://github.com/adnogpu/newclass) 改编，遵循 [MIT License](LICENSE)。NewClass 原作者及上游贡献者的版权归其各自权利人所有。
- 本地验证码识别使用 [ddddocr 模型](third_party/ddddocr-LICENSE) 与 [ONNX Runtime](https://github.com/microsoft/onnxruntime)。
- 「安小信课表」是针对安徽信息工程学院的社区适配版本，与安徽信息工程学院及 NewClass 上游官方没有隶属关系。
