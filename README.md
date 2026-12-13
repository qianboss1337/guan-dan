<p align="center">
  <img src="icon.svg" width="160" alt="一起来掼蛋图标">
</p>

<h1 align="center">一起来掼蛋</h1>

<p align="center">
  <b>在 iPhone 和网页上打掼蛋。</b>单机 AI 对局与同 WiFi 局域网联机，
  两副牌、逢人配、炸弹、进贡还贡、升级打 A，规则完整，真随机洗牌不控牌。
</p>

<p align="center">
  <img src="https://img.shields.io/github/v/release/qianboss1337/guan-dan?label=%E6%9C%80%E6%96%B0%E7%89%88%E6%9C%AC&color=blue&logo=github" alt="最新版本">
  <img src="https://img.shields.io/github/downloads/qianboss1337/guan-dan/total?label=%E4%B8%8B%E8%BD%BD%E9%87%8F&color=brightgreen" alt="下载量">
  <img src="https://img.shields.io/badge/iOS-16%2B-lightgrey?logo=apple" alt="iOS 16+">
  <img src="https://img.shields.io/github/license/qianboss1337/guan-dan?label=%E8%AE%B8%E5%8F%AF%E8%AF%81&color=orange" alt="许可证 GPL-3.0">
</p>

<p align="center">
  <a href="https://github.com/qianboss1337/guan-dan/releases"><b>下载 App</b></a> ·
  <a href="https://qianboss1337.github.io/guan-dan/">网页版直接玩</a> ·
  <a href="#更新日志">更新日志</a>
</p>

<p align="center">
  <img src="docs/screenshots/home.png" width="49%" alt="首页主题">
  <img src="docs/screenshots/table.png" width="49%" alt="局内对局">
</p>

---

## 玩法

- **快速开始**：只打一副牌，打完立即结算，轻松短局。
- **完整对局**：升级打 A，进贡、还贡、抗贡、接风全有，经典长局。
- **局域网联机**（App 版）：同 WiFi 建房，分享 IP:端口给朋友加入；空座可手动加 AI 补位，真人可点准备，座位满房主开局；掉线自动托管代打，重连回来继续打。联机固定完整对局。网页版不能联机，请下载 App 版。

出牌逆时针，下家在右手边。每回合 15 秒倒计时，无牌可管会自动提示。

## 特色

- 🎨 **两套按钮风格**：国风金玉 / 现代电竞，设置里自由切换，局内、首页、弹窗全部跟随。
- 🖼️ **3 套首页主题**：赌场牌桌 / 国风庭院 / 海边落日，每次打开随机一张。
- 🌀 **陀螺仪漂浮牌**：首页 9 张漂浮牌可拖动，倾斜手机跟着晃，还会拖出金色粒子。
- 🃏 **8 套椭圆牌桌**：皇家深蓝、翡翠竹韵、朱砂祥云、紫夜星河、黑金曜石、青花瓷韵、丝绒酒红、深海听涛，设置里切换并记住。
- 👥 **AI 头像随机**：男 4 女 4 共 8 个真人头像，每局随机抽取不重复，名字和语音跟性别匹配。
- 🔊 **真人语音**：424 条人物语音播报牌型，炸弹报具体张数，还有唢呐锣鼓 BGM。
- ⚡ **120 帧**：iPhone 高刷屏满帧运行，发牌动画流畅不掉帧。
- 🔔 **新版本检测**（App 版）：打开游戏自动检查发布页，有新版弹窗提示，一键去下载。
- 🧭 **启动往左转**：打开自动横屏，左右自由翻转；支持 iOS 游戏模式。
- 🔋 状态栏显示真实时间、电量和网络状态。

## 操作小贴士

- 滑动选牌，点空白取消；短按组合整组选，长按约 0.4 秒选单张。
- 「一键理」按牌型分组排好，列底有彩色标签；花色按钮一键选取该花色同花顺。
- 「提示」不拆同花顺，先用散牌管牌。
- 按住空白处全屏透明看牌，松开恢复。
- 托管后 AI 代打，随时可恢复自己打。

## 更新日志

### V1.1.4
- 🧭 彻底修复屏幕双翻

### V1.1.3
- 🧭 修复APP启动方向
- 🌀 首页添加陀螺仪，漂浮牌可根据手机倾斜移动（漂浮牌可按住拖动）

### V1.1.2
- 🖼️ 加入了3套首页主题

### V1.1.1
- 🎨 加入了2套局内按钮风格
- 🛠️ 本次更新修复了一些已知bug

### V1.1
- 📶 局域网联机上线，同 WiFi 建房与好友同桌

### V1.0
- 🎉 一起来掼蛋 V1.0 首发

## 说明

- 网页版请横屏游玩；浏览器限制下需点一下屏幕才有声音。
- iOS 版为未签名 IPA，需侧载安装；安卓版后续推出。
- 局域网联机一期为手动输入 IP:端口加入，自动发现房间后续加入。

## 开发

- 引擎：Godot 4.4.1
- 结构：`scripts/main.gd` 界面与流程，`scripts/engine.gd` 规则，`scripts/ai.gd` AI，`scripts/lan.gd` 局域网联机，`scripts/sound.gd` 声音与语音。
- 测试：`godot --headless --path . --script tests/test_engine.gd`（规则）、`tests/selftest.gd`（单机）、`tests/test_lan.gd`（联机）、`tests/test_sound.gd`（声音）。
- 仓库中二进制素材以 `.b64` 文本存放，导出前运行 `decode_assets.py` 还原。
- iOS 原生插件在 `ios/plugins/`（电量、启动方向），打包时由 CI 现场编译。

## 许可

本项目采用 [GPL-3.0](LICENSE) 许可。游戏内「开源许可」页（首页右上角）含 Godot Engine（MIT）与 Noto 字体（OFL 1.1）的许可声明。
