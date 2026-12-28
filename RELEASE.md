# 安小信课表 Android 发布说明

Android 正式版由两部分组成：

1. 始终使用同一把 release 密钥签名；
2. GitHub Actions 将签名 APK 与更新元数据发布到本仓库的 `latest` 滚动 Release。

应用内更新只访问构建时写入的 `owner/repo`。工作流会自动使用 `github.repository`，不需要把仓库名写死在源码里。

## 本机签名材料

当前工作区已经生成独立于 Android 调试证书的发布密钥，并配置了本机 Gradle 签名：

- 主密钥库：`D:\anxtool\signing\anxinclass-release.p12`
- 凭据与本机说明：`D:\anxtool\signing\credentials.txt`
- 第二份备份：`D:\anxtool\signing-backup\`
- 供 GitHub Secrets 使用的文本：`D:\anxtool\signing\github-secrets\`
- 本机 Gradle 配置：`android/app/key.properties`（已被 Git 忽略）

密钥为 RSA 4096、PKCS12、alias `anxinclass`，有效期 10950 天。凭据文件包含私钥口令，不能提交、上传到公开仓库、发到群里或贴进聊天。请把密钥库和凭据另存到离线 U 盘或密码管理器；两处本地副本在同一台电脑上，不能替代异地备份。

私钥丢失或忘记口令后无法找回，也无法再发布可覆盖旧正式版的升级包。更换密钥等于更换签名，用户必须卸载重装。

## 配置 GitHub

以下步骤在仓库创建后、第一次发布前执行一次。仓库需要是公开仓库，其他用户才能匿名读取 Releases 中的更新。

1. 本项目使用公开仓库 [`JOKER-ux56/anxinclass-aiit`](https://github.com/JOKER-ux56/anxinclass-aiit)，其 `upstream` 指向原作者仓库 `adnogpu/newclass`，`origin` 指向本项目的发布仓库。
2. 登录 GitHub CLI：`gh auth login`。
3. 把本机源码推送到自己的仓库，不要向 `adnogpu/newclass` 推送。
4. 配置四个 Actions Secrets（在仓库 `Settings → Secrets and variables → Actions`，或使用下面命令）。`OWNER/REPO` 换成自己的仓库。

```powershell
$repo = 'JOKER-ux56/anxinclass-aiit'
$dir = 'D:\anxtool\signing\github-secrets'
Get-Content -Raw "$dir\ANDROID_KEYSTORE_BASE64.txt" | gh secret set ANDROID_KEYSTORE_BASE64 --repo $repo
Get-Content -Raw "$dir\ANDROID_KEYSTORE_PASSWORD.txt" | gh secret set ANDROID_KEYSTORE_PASSWORD --repo $repo
Get-Content -Raw "$dir\ANDROID_KEY_ALIAS.txt" | gh secret set ANDROID_KEY_ALIAS --repo $repo
Get-Content -Raw "$dir\ANDROID_KEY_PASSWORD.txt" | gh secret set ANDROID_KEY_PASSWORD --repo $repo
```

不要把 secret 内容打印到日志或聊天。工作流只在 GitHub 托管的临时 runner 上解码密钥，任务结束后 runner 销毁。

## 本机构建正式包

在 `D:\anxtool\app` 使用已安装的 Flutter/JDK。签名材料已配置，不需要额外传口令：

```powershell
flutter build apk --release --no-pub --dart-define=NEWCLASS_USAGE=false --dart-define=ANXIN_UPDATE_REPOSITORY=JOKER-ux56/anxinclass-aiit
```

正式包必须同时传入上面的仓库 define，否则应用内自动更新没有内置更新源。GitHub Actions 会自动使用当前仓库名。

正式 APK 位于 `build\app\outputs\flutter-apk\app-release.apk`。没有 `android/app/key.properties` 时 Gradle 会退回调试签名，因此不能把那种产物当作正式包；CI 工作流会检查证书并拒绝发布 `CN=Android Debug`。

生成更新资产：

```powershell
dart run tool/anxin_release.dart --apk build/app/outputs/flutter-apk/app-release.apk --output build/release
```

输出：

- `newclass.apk`：上传给用户的实际文件，文件名必须固定；
- `version.json`：版本名、versionCode、大小、SHA-256、发布时间、更新说明及历史；
- `SHA256SUMS.txt`：人工下载后的校验值；
- `release-notes.txt`：Release 页面说明。

## 发布新版

1. 修改 `pubspec.yaml` 的 `version: X.Y.Z+N`，同步更新 `CHANGELOG.md` 中同版本段落。`N` 是 Android `versionCode`，每个新发布必须严格递增。
2. 提交并推送到默认分支。
3. 打开仓库 `Actions → Android Release → Run workflow`。
4. 先选 `build-only` 验证签名与产物；确认后选 `publish`，工作流会构建、验签、生成元数据并更新 `latest` 滚动 Release。

工作流为 `.github/workflows/android-release.yml`。发布资产固定为 `newclass.apk`、`version.json`、`SHA256SUMS.txt`；不要重命名它们。应用读取：

```text
https://github.com/JOKER-ux56/anxinclass-aiit/releases/download/latest/version.json
https://github.com/JOKER-ux56/anxinclass-aiit/releases/download/latest/newclass.apk
```

## 升级规则

- 只有 `versionCode` 更高、版本名/大小/摘要匹配且签名与原安装一致的 APK 才能覆盖安装。
- 当前调试签名包与正式签名包证书不同。第一次切到正式版必须先卸载旧调试版，再安装正式签名版。
- 正式版 1.10.4 的 `versionCode` 为 44，2.10.1 为 21001。以后发布必须使用同一正式发布密钥，并继续提高版本号。
- `latest` 是滚动发行标签，仓库最新的 `version.json` 与 `newclass.apk` 必须来自同一次工作流，不能单独替换其中一个。
