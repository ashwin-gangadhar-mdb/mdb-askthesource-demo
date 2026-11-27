import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
import { nodePolyfills } from 'vite-plugin-node-polyfills';

export default defineConfig({
  plugins: [
    react(),
    // LeafyGreen's Emotion wrapper includes Node-based streaming helpers.
    nodePolyfills({
      include: ['buffer', 'events', 'process', 'stream', 'string_decoder', 'util'],
      globals: { Buffer: true, process: true, global: false },
    }),
  ],
});
