# LocalGallery (本地画廊)

专为 NAS 本地图片与画师图集打造的轻量级 Docker 浏览服务，适合配合 `FeiNiuPlay` iOS 客户端或浏览器使用。

## 核心特性
- **三级结构自动归档**：`画师目录 / 年份分卷 / 图片文件`，自动过滤 `.txt` 等非图片文件
- **日期倒序 + 同日自然页序**：自动解析 `YYYY.MM.DD` 等日期前缀，最新日期排在最前，同组图片按自然数字顺序排列
- **跨卷无缝阅读**：支持条漫模式、左翻页、右翻页，读完一卷自动衔接下一卷
- **按需扫盘不唤醒硬盘**：启动仅读取缓存索引，仅在点击右上角刷新按钮时扫描硬盘
- **图库管理**：支持在阅读中设置画师封面、下载原图、单张或批量删除图片

## Docker Compose 部署

```yaml
services:
  local-gallery:
    build: .
    container_name: local-gallery
    restart: unless-stopped
    ports:
      - "5010:5010"
    environment:
      - GALLERY_NAME=本地画廊
      - PORT=5010
    volumes:
      - /path/to/your/images:/library:rw
      - ./cache:/cache
```

启动后访问 `http://<你的NAS_IP>:5010`，点击右上角刷新按钮即可完成首次扫描。
