# 前后端合并为单容器：先构建 Vue 前端，产物塞进 Spring Boot 的 static 目录，
# 再由 Spring Boot 一个进程同时提供页面 + API + HLS。
FROM node:20-alpine AS frontend
WORKDIR /fe
COPY frontend/package*.json ./
RUN npm install
COPY frontend/ ./
RUN npm run build

FROM maven:3.9-eclipse-temurin-17 AS builder
WORKDIR /build
COPY backend/pom.xml .
RUN mvn dependency:go-offline -q
COPY backend/src ./src
COPY --from=frontend /fe/dist ./src/main/resources/static
RUN mvn package -DskipTests -q

FROM eclipse-temurin:17-jre-jammy
RUN apt-get update && apt-get install -y ffmpeg curl && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY --from=builder /build/target/tiktoknas-backend-1.0.0.jar app.jar
RUN mkdir -p /data/covers /data/hls /videos
EXPOSE 8080
ENTRYPOINT ["java", "-jar", "app.jar"]
