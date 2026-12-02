import { defineConfig } from 'vitest/config';
import path from 'node:path';

// Mirrors tsconfig.json's "@/*" -> "./*" path mapping so tests import the
// same modules the app does (ADM-10 first console tests).
export default defineConfig({
  resolve: {
    alias: {
      '@': path.resolve(__dirname, '.'),
    },
  },
  test: {
    environment: 'node', // token-store's SSR guards rely on `document` being undefined
    include: ['lib/**/*.test.ts'],
  },
});
