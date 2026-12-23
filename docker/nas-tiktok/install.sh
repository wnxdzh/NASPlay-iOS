#!/bin/bash
# TikTok for NAS - 飞牛 fnOS 一键部署脚本
# 用法: bash install.sh
set -e

cd "$(dirname "$0")"
echo "=========================================="
echo " TikTok for NAS - 飞牛 fnOS 部署"
echo "=========================================="

# 1. 检查 docker
if ! command -v docker >/dev/null 2>&1; then
  echo "[错误] 未找到 docker 命令，请先在飞牛「应用中心」安装 Docker。" >&2
  exit 1
fi

# 2. 兼容 docker compose / docker-compose
if docker compose version >/dev/null 2>&1; then
  COMPOSE="docker compose"
elif command -v docker-compose >/dev/null 2>&1; then
  COMPOSE="docker-compose"
else
  echo "[错误] 未找到 docker compose 插件。" >&2
  exit 1
fi
echo "[信息] 使用命令: $COMPOSE"

# 3. 检查视频目录
VIDEO_DIR="/path/to/videos"
if [ -d "$VIDEO_DIR" ]; then
  echo "[信息] 视频目录存在: $VIDEO_DIR"
else
  echo "[警告] 视频目录不存在: $VIDEO_DIR"
  echo "        请先确认飞牛上视频文件夹的真实路径，"
  echo "        修改 docker-compose.yml 中 backend.volumes 的挂载路径后再继续。"
  read -r -p "        仍要继续部署吗? [y/N] " ans
  case "$ans" in
    [yY]*) ;;
    *) echo "已取消。"; exit 1 ;;
  esac
fi

# 4. 构建镜像并启动
echo "[信息] 开始构建镜像并启动容器（首次构建较慢，请耐心等待）..."
$COMPOSE up -d --build

echo ""
echo "=========================================="
echo " 部署完成"
echo "=========================================="
$COMPOSE ps
echo ""
echo "访问地址:  http://192.168.1.100:13000"
echo "后端 API:  http://192.168.1.100:18080"
echo ""
echo "查看日志:  $COMPOSE logs -f"
echo "若打不开页面，请确认飞牛防火墙/安全设置已放行 13000、18080 端口。"
