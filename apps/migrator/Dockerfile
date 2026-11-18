FROM node:22-bookworm AS build

WORKDIR /workspace
RUN corepack enable

COPY package.json pnpm-lock.yaml pnpm-workspace.yaml ./
COPY apps/migrator/package.json apps/migrator/package.json
RUN pnpm install --frozen-lockfile

COPY apps/migrator apps/migrator
RUN pnpm --filter @grocery-tracker/migrator run build
RUN pnpm --filter @grocery-tracker/migrator deploy --legacy --prod /app

FROM node:22-bookworm-slim AS runtime

WORKDIR /app
ENV NODE_ENV=production

COPY --from=build /app ./
COPY --from=build /workspace/apps/migrator/migrations ./migrations

CMD ["node", "dist/index.js"]
