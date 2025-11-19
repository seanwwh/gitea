#!/bin/bash
# 构建自定义 Gitea Docker 镜像的脚本
# 此版本的 Gitea 支持 LFS 动态 URL 检测,可以同时支持内网和外网访问

set -e

# 配置参数
IMAGE_NAME="${IMAGE_NAME:-gitea-custom-lfs}"
IMAGE_TAG="${IMAGE_TAG:-latest}"
DOCKERFILE="${DOCKERFILE:-Dockerfile.custom}"

echo "=========================================="
echo "构建自定义 Gitea Docker 镜像"
echo "=========================================="
echo "镜像名称: ${IMAGE_NAME}:${IMAGE_TAG}"
echo "Dockerfile: ${DOCKERFILE}"
echo "=========================================="

# 检查 Docker 是否安装
if ! command -v docker &> /dev/null; then
    echo "错误: Docker 未安装或未在 PATH 中"
    exit 1
fi

# 检查 Dockerfile 是否存在
if [ ! -f "${DOCKERFILE}" ]; then
    echo "错误: Dockerfile ${DOCKERFILE} 不存在"
    exit 1
fi

# 构建镜像
echo "开始构建镜像..."
docker build \
    -f "${DOCKERFILE}" \
    -t "${IMAGE_NAME}:${IMAGE_TAG}" \
    --build-arg TAGS="bindata sqlite sqlite_unlock_notify" \
    .

if [ $? -eq 0 ]; then
    echo ""
    echo "=========================================="
    echo "构建成功!"
    echo "=========================================="
    echo "镜像: ${IMAGE_NAME}:${IMAGE_TAG}"
    echo ""
    echo "使用方法:"
    echo "  docker run -d \\"
    echo "    --name gitea \\"
    echo "    -p 3000:3000 \\"
    echo "    -p 2222:22 \\"
    echo "    -v /path/to/data:/data \\"
    echo "    ${IMAGE_NAME}:${IMAGE_TAG}"
    echo ""
    echo "配置说明:"
    echo "  在 app.ini 中设置:"
    echo "  [server]"
    echo "  ROOT_URL = http://192.168.1.64:3000/"
    echo "  PUBLIC_URL_DETECTION = auto"
    echo ""
    echo "这样配置后,LFS 会根据客户端访问的 IP 自动生成正确的 URL"
    echo "=========================================="
else
    echo ""
    echo "=========================================="
    echo "构建失败!"
    echo "=========================================="
    exit 1
fi
