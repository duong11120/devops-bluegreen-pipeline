FROM node:26-alpine AS test

WORKDIR /mydir

COPY package*.json ./
RUN npm ci

COPY . .
RUN npm test

FROM node:26-alpine AS production

WORKDIR /mydir

COPY package*.json ./
COPY --from=test /mydir/public ./public
COPY --from=test /mydir/pages ./pages
RUN npm ci --omit=dev

COPY --from=test /mydir/adminService.js ./adminService.js

RUN addgroup -S app && adduser -S app -G app

USER app

CMD [ "node", "adminService.js" ]