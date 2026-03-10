FROM node:20-slim

WORKDIR /app

COPY package.json package-lock.json* ./
RUN npm ci --omit=dev

COPY index.js ./

USER 1000
EXPOSE 8080

CMD ["node", "index.js"]
