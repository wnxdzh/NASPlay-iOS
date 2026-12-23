FROM node:22-alpine

RUN sed -i 's/dl-cdn.alpinelinux.org/mirrors.aliyun.com/g' /etc/apk/repositories \
    && apk add --no-cache python3 py3-pillow

WORKDIR /app
COPY app /app/app

ENV LIBRARY_DIR=/library \
    CACHE_DIR=/cache \
    PORT=5010 \
    PYTHONUNBUFFERED=1

EXPOSE 5010

CMD ["python3", "-m", "app.server"]
