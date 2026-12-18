import type { Metadata, Viewport } from 'next';
import { Atkinson_Hyperlegible_Next } from 'next/font/google';
import './globals.css';
import './operacao.css';

const fonte = Atkinson_Hyperlegible_Next({ subsets: ['latin'], variable: '--fonte', display: 'swap', adjustFontFallback: false });

export const metadata: Metadata = {
  title: { default: 'Vigilância Sanitária Municipal', template: '%s | Vigilância Sanitária Municipal' },
  description: 'Sistema de licenciamento e fiscalização sanitária municipal',
};

export const viewport: Viewport = { themeColor: '#0f4c4a' };

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="pt-BR" className={fonte.variable}>
      <body>{children}</body>
    </html>
  );
}
