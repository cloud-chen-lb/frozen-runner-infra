FROM node:22-slim
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev
COPY index.js notifier.js ./
USER node
CMD ["./node_modules/.bin/functions-framework", "--target=notifyTelegram", "--signature-type=http"]
