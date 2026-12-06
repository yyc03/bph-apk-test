# APK 自动冒烟测试（GitHub Actions）

在 GitHub 免费服务器上跑安卓模拟器，自动完成：下载 APK → 装包 →（可选）塞模组数据 → 启动游戏 → 等 30 秒 → 截图 → 拉日志和崩溃文件 → 打包成附件。每个新包先在这里过一遍，过了再上真机。

**仓库里只有流水线和脚本，不放 APK 本体。** APK 运行时从 gofile（或直链）下载。

## 怎么用

1. 打开仓库的 **Actions** 标签页
2. 左边选 **Backpack Hero APK Smoke Test**（Oink 选 **Oink Loader Smoke Test**）
3. 点 **Run workflow**，填：
   - `apk_url`：gofile 分享链接（`https://gofile.io/d/...`）或 APK 直链
   - `apk_md5`：期望 MD5（可选，填了会校验，不对直接判失败）
   - `farlands_url`：Farlands 压缩包链接（可选；填了会自动解压并塞进游戏的 Mods 文件夹）
   - `label`：这次测试的名字，比如 `A2`（可选，会出现在附件名里）
4. 等跑完（一般几分钟），点开这次运行，在页面底部 **Artifacts** 下载附件包

## 怎么看结果

附件包里有：

- `summary.txt` — 先看这个：一句话结论（装上没有、30 秒后还活着没有、MD5 对不对、有没有 tombstone、mods.log 最后 40 行）
- `screenshot.png` — 启动 30 秒后的画面（主菜单还是黑屏/桌面）
- `mods.log` — 游戏模组日志（看 `BPH:` 开头的诊断行）
- `tombstone_*` — 崩溃文件（有就是崩了）
- `logcat-filtered.txt` / `logcat-full.txt` — 系统日志
- `install.txt` — 安装输出

运行是绿色 = 进程活着；红色 = 崩了或没装上（附件照样有，照样能看原因）。

Oink 版附件里看 `log.txt`：有这个文件说明加载器走到了写日志那步；没有 = 死在更早（符号/指令/加载问题）。

## 已知限制（重要）

- 模拟器是 **x86_64 + ARM 转译层**（API 34 google_apis 自带 libndk_translation），不是原生 ARM。逻辑崩溃（扫描路径、容器、日志、UI）能抓；崩溃地址（PC）和真机 tombstone 对不上。
- 真机是安卓 10（API 29），模拟器是 API 34：存储权限等行为有差异。
- 模拟器显卡是软件渲染（SwiftShader），**复现不了麒麟 Mali-G77 驱动的问题**。Oink 在这里通过 ≠ 平板上能跑；平板仍是最终判定。
- gofile 链接解析依赖 gofile 当前的网页接口（游客 token + wt）；如果 gofile 改版导致解析失败，改用 APK 直链即可，脚本会自动走直链下载。

## 文件说明

- `.github/workflows/bph-test.yml` — 背包英雄流水线
- `.github/workflows/oink-test.yml` — Oink 流水线
- `scripts/run_test.sh` / `scripts/run_oink_test.sh` — 模拟器里执行的测试步骤
- `scripts/download_file.sh` + `scripts/resolve_gofile.py` — 下载（含 gofile 分享链解析）
