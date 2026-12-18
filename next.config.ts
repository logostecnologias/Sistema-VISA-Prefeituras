import type { NextConfig } from 'next';

const nextConfig: NextConfig = {
  turbopack:{root:process.cwd()},
  // fotos de inspeção chegam por Server Action
  experimental: { serverActions: { bodySizeLimit: '25mb' } },
};

export default nextConfig;
