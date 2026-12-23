# NASPlay-iOS (iOS 客户端 + NAS 配套 Docker 一体化仓库)

一套专为本地 NAS 私人媒体库打造的**一体化开源方案**，包含：
- **iOS 原生客户端（`FeiNiuPlay/`）**：聚合刷本地短视频与浏览本地图片/漫画图库
- **本地画廊 Docker（`docker/local-gallery/`）**：按画师封面 / 年份分卷 / 日期倒序组织本地散图
- **本地短视频 Docker（`docker/nas-tiktok/`）**：抖音风格竖屏刷本地/SMB 视频服务

## 仓库目录结构
- `FeiNiuPlay/`：SwiftUI + UIKit 120Hz 原生 iOS 客户端源码
- `docker/local-gallery/`：Python + Pillow 轻量级本地画廊服务（端口 `5010`）
- `docker/nas-tiktok/`：Spring Boot + Vue3 + Nginx 本地短视频服务（端口 `13000`）

## 主要功能

### 1. 刷本地短视频（配套 `docker/nas-tiktok`）
- 竖屏上下滑切换本地 NAS 视频，支持原生 `AVPlayerLayer` 硬解与邻近视频预加载
- 单手横向滑动按比例精准快进、顶部灵动岛下方实时进度胶囊、长按 `2× / 3× / 4×` 倍速快进
- 收藏、文件夹分类筛选、随机乱序、播放统计与去重管理

### 2. 浏览本地图片与漫画（配套 `local-gallery` / `Komga`）
- **插件化图库接入**：支持标准 `local-gallery` 协议与 `Komga` REST API，启动按需连接，支持随时添加多个本地 Docker 来源
- **120Hz 丝滑阅读**：后台线程提前解码原图，原图仅加载进运行内存（RAM）不写手机闪存
- **多模式阅读**：支持条漫（零间距无缝 / 可选日期分割）、左翻页、右翻页、双指/双击缩放、跨卷无缝连翻
- **图库管理**：阅读时长按屏幕震动进入三列批量管理，支持批量删除与设为画师封面

### 3. 单手快捷交互
- 轻点右边缘透明小竖条呼出底部半屏切换面板
- 保留完整左侧栏与最近阅读续看
- 全局右边缘向内滑动「松手返回」

## 构建方式
1. 安装 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 并运行 `xcodegen generate` 生成 `FeiNiuPlay.xcodeproj`。
2. 在 App 内设置或侧边栏填入你的本地 NAS Docker 地址（如 `http://192.168.1.100:5010`、`http://192.168.1.100:13000`）。
3. 也可直接使用仓库内置的 `.github/workflows/build-ipa.yml` 生成未签名 IPA，配合 SideStore / AltStore 安装。
