FROM registry.access.redhat.com/ubi9/nodejs-20:latest

USER 0
WORKDIR /app

COPY package*.json ./
RUN npm ci --omit=dev

COPY src ./src

EXPOSE 3000

CMD ["npm", "start"]
