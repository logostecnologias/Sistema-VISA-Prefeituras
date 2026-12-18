'use client';
/* eslint-disable @next/next/no-img-element */
import { useEffect, useState } from 'react';
import type { FotoEntrada } from '@/lib/marca';

const INTERVALO = 7000;

/**
 * Fotos da cidade atrás do painel da entrada: trocam devagar, com uma leve aproximação.
 * Um véu petróleo garante leitura do texto por cima.
 * Quem pede menos movimento vê as fotos paradas (troca só pelas bolinhas).
 */
export function VitrineCidade({ fotos }: { fotos: FotoEntrada[] }) {
  const [atual, setAtual] = useState(0);
  const [pausado, setPausado] = useState(false);
  const [semMovimento, setSemMovimento] = useState(false);

  useEffect(() => {
    const mq = window.matchMedia('(prefers-reduced-motion: reduce)');
    const ler = () => setSemMovimento(mq.matches);
    ler();
    mq.addEventListener('change', ler);
    return () => mq.removeEventListener('change', ler);
  }, []);

  useEffect(() => {
    if (fotos.length < 2 || pausado || semMovimento) return;
    const t = setTimeout(() => setAtual((i) => (i + 1) % fotos.length), INTERVALO);
    return () => clearTimeout(t);
  }, [atual, pausado, semMovimento, fotos.length]);

  const foto = fotos[atual];

  return (
    <>
      <div className="vitrine" aria-hidden="true">
        {fotos.map((f, i) => (
          <img
            key={f.url}
            src={f.url}
            alt=""
            loading={i === 0 ? 'eager' : 'lazy'}
            className={`${i === atual ? 'atual' : ''}${i === atual && !semMovimento ? ' aproximar' : ''}`}
          />
        ))}
        <div className="veu" />
      </div>

      <div
        className="vitrine-legenda"
        onMouseEnter={() => setPausado(true)}
        onMouseLeave={() => setPausado(false)}
        onFocus={() => setPausado(true)}
        onBlur={() => setPausado(false)}
      >
        {(foto?.legenda || foto?.credito) && (
          <p aria-live="polite">
            {foto.legenda && (
              <svg className="alfinete" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor"
                strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                <path d="M20 10c0 4.99-5.54 10.19-7.4 11.8a1 1 0 0 1-1.2 0C9.54 20.19 4 14.99 4 10a8 8 0 0 1 16 0" />
                <circle cx="12" cy="10" r="3" />
              </svg>
            )}
            {foto.legenda && <strong>{foto.legenda}</strong>}
            {foto.legenda && foto.credito && <span className="ponto"> · </span>}
            {foto.credito && <span className="credito">{foto.credito}</span>}
          </p>
        )}
        {fotos.length > 1 && (
          <div className="pontos" role="group" aria-label="Fotos da cidade">
            {fotos.map((f, i) => (
              <button
                key={f.url}
                type="button"
                onClick={() => setAtual(i)}
                aria-label={`Foto ${i + 1}${f.legenda ? `: ${f.legenda}` : ''}`}
                aria-pressed={i === atual}
              />
            ))}
          </div>
        )}
      </div>
    </>
  );
}
