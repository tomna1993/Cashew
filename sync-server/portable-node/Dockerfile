FROM node:22-alpine
WORKDIR /app
COPY server.js .
ENV DATA_DIR=/data
ENV PORT=8080
VOLUME ["/data"]
EXPOSE 8080
CMD ["node", "server.js"]
