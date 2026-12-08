# GYM TRACKER

Registro pessoal de musculação que funciona no navegador e pode ser instalado na Tela de Início do iPhone (PWA). **Versão experimental.**

> **Baseado no GymMane por InlitX** — https://github.com/InlitX/GymMane (GPL-3.0, termo adicional §7(b)).
> Este projeto é uma adaptação independente, não oficial, e não é mantido pelo autor original.

**Endereço do app:** https://gymtracker-matheus.github.io/gym-tracker/

## Privacidade

- Todos os dados ficam **somente no aparelho**, no armazenamento do navegador (IndexedDB). Não há servidor, conta, telemetria nem envio automático de dados.
- O site é estático: o GitHub Pages entrega apenas os arquivos do app.
- **O navegador pode apagar dados de sites** (por exemplo, ao remover o app da Tela de Início ou por falta de espaço). Exporte backups regularmente em *Configurações → Dados e cópia de segurança → Dados e segurança*. Cópias internas do app não protegem contra isso.

## Uso no iPhone

1. Abra https://gymtracker-matheus.github.io/gym-tracker/ no **Safari**.
2. Toque em **Compartilhar → Adicionar à Tela de Início**.
3. Abra pelo ícone. Na primeira abertura é preciso internet (cerca de 25 MB). Depois o app funciona offline.

Atualizações são oferecidas dentro do app e só são aplicadas quando você confirma, fora de um treino em andamento. Os dados são preservados.

## Divisão semanal

A divisão semanal (ficha de cada dia) é pessoal e **não faz parte deste repositório**. Configure-a no app (*Configurações → Treino → Divisão semanal*) ou importe um arquivo JSON no protocolo `gym-tracker-ia`. Um exemplo fictício está em `scripts/testes_e2e/divisao_ficticia.json`.

## Compilar

Requer Flutter 3.41.9 (Dart 3.11.5).

```
cd app
flutter pub get
flutter build web --release --wasm --no-web-resources-cdn --pwa-strategy=none --base-href /gym-tracker/ \
  --dart-define=GT_PUBLIC=true --dart-define=GT_REVISION=<revisao> --dart-define=GT_BUILD_ID=<build-id> --dart-define=GT_BUILT_AT="<data>"
python ../scripts/gt_postbuild.py build/web <revisao> <build-id> "<data>" --publica
```

`GT_PUBLIC=true` (build publicada) remove na compilação os ganchos de teste automatizado e a leitura da configuração local do PC. Sem essa opção a build é a de teste, usada só localmente.

O script `scripts/build_web.ps1 -Publica` automatiza esses passos no Windows. O pós-processamento gera o Service Worker (`scripts/pwa/sw.template.js`) e faz a varredura de privacidade da build.

## Licenças

- **Código:** GNU GPL-3.0 (`app/LICENSE`), com o termo adicional do GymMane (`app/ADDITIONAL_TERMS.md`): obras baseadas devem creditar "Based on GymMane by InlitX". Este repositório é o código-fonte correspondente ao site publicado.
- **Ilustrações e animações de exercícios:** CC BY-SA 4.0 — Workout Guide (Bryl Lim), Everkinetic e Open Exercise Art (Alex Mollard). Detalhes em `app/CREDITS.md`.
- **Fontes:** SIL Open Font License 1.1 (Nunito, Anton, Archivo, Space Mono, Instrument Serif); Roboto: Apache-2.0 (`app/assets/fonts/Roboto-LICENSE.txt`).
- **Ícone e imagens padrão do GYM TRACKER:** desenhados por script (`scripts/gerar_icones.py`), distribuídos sob a mesma licença do código.

Sem garantia, nos termos da GPL-3.0.
