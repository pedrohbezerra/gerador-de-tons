# Gerador de tons

App nativo para macOS (SwiftUI + AVAudioEngine) que gera tons de 1 a 20000 Hz, feito para experimentos com **figuras de Chladni**.

## Recursos

- Ondas senoidal, quadrada, triangular e dente de serra
- Slider logarítmico, campo de texto e seletor de notas (Dó0–Si8), com nota mais próxima e desvio em cents
- Ajuste fino: ±0,1 Hz, ±1 Hz e ±½ tom
- Visualização da onda em tempo real e controle de volume (sem cliques ao iniciar/parar)
- **Harmônicos salvos**: guarde as frequências de ressonância com nome e observações, toque com um clique, exporte/importe CSV (`;`, vírgula decimal — abre direto no Excel)
- Exportação de `.wav` (1 a 60 s)

## Atalhos

| Tecla | Ação |
|---|---|
| Espaço | Iniciar / parar |
| ↑ / ↓ | ± 1 semitom |
| ← / → | ± 1 Hz (com ⇧: ± 0,1 Hz) |
| ⌘S | Salvar harmônico |

## Compilar

Requer macOS 14+ e as Command Line Tools do Xcode.

```bash
./build.sh
```

Gera `build/Gerador de tons.app` (binário universal arm64 + x86_64, assinado ad-hoc). Na primeira abertura em outro Mac, clique com o botão direito → **Abrir**.
