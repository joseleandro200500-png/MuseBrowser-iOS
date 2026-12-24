# Muse Browser para iOS — 1.17.8

Projeto Swift/SwiftUI + WKWebView, bundle `br.com.muse.browser`.

**Honestidade sobre limites do iOS:**
- O motor é o **WebKit** do sistema — a Apple não permite Chromium nem
  outro motor no iPhone.
- **Sem extensões do Chrome** (DANFe etc. não existem no iOS).
- Instalar fora da App Store exige **AltStore/SideStore** com seu
  Apple ID, ou conta de desenvolvedor Apple.

## O que tem nesta versão
- Guias múltiplas, modo anônimo, barra de endereço inteligente
  (pesquisa no Google quando não é endereço).
- Favoritos, histórico (200 itens) e downloads básicos, salvos no
  aparelho; arquivos baixados vão para Documentos/Downloads do app.
- **Bloqueador de anúncios embutido** (`WKContentRuleList`), ligado
  por padrão, com botão liga/desliga no menu ⋮:
  - ~191,8 mil domínios de anúncio/rastreio (EasyList/EasyPrivacy/
    AdGuard, listas compiladas em 2026-12-23), divididos em 4 listas
    de ~48 mil regras para ficar abaixo do limite do WebKit, mais
    ~10 mil regras de endereço e 3.928 seletores cosméticos.
  - Só bloqueia recurso de **terceira parte**; infraestrutura de
    vídeo (googlevideo/ytimg/ggpht) nunca é bloqueada, para o
    YouTube não pausar. Varejo Fácil, gov.br e bancos ficam fora do
    cosmético.
  - Na primeira abertura o WebKit compila as listas (pode levar
    alguns segundos); depois fica em cache do sistema.
  - Regenerar as listas: `python3 tools/gerar_regras.py <pasta
    assets/adblock>` (licenças GPL-3.0/CC BY-SA das listas).

## Sem Mac: gerar o IPA no GitHub Actions (grátis)
1. Crie um repositório no GitHub e suba esta pasta (o workflow em
   `.github/workflows/build-ios.yml` compila num Mac da nuvem,
   grátis em repositório público; também roda em **Actions → Build
   Muse Browser iOS → Run workflow**).
2. Quando terminar, baixe o artefato **MuseBrowser-ipa** e
   descompacte: dentro está o `MuseBrowser.ipa` **sem assinatura**
   (é assim mesmo; quem assina é o AltStore/SideStore com seu
   Apple ID).

## Instalar com AltStore (Windows ou Mac)
1. Instale o **AltServer** de altstore.io no PC e o iTunes/iCloud
   **do site da Apple** (não os da Microsoft Store).
2. Conecte o iPhone no cabo, confie no computador, e instale o
   AltStore no celular pelo ícone do AltServer.
3. No iPhone, abra o AltStore, entre com seu Apple ID e instale o
   `MuseBrowser.ipa` (Meus Apps → +).
4. Em **Ajustes → Geral → VPN e Gerenciamento de Dispositivo**,
   confie no seu Apple ID.
5. Com Apple ID gratuito o app vale **7 dias**; o AltServer renova
   sozinho pelo Wi-Fi quando o PC está ligado na mesma rede.
   Limite da Apple: 3 apps sideloaded por vez.

## Instalar com SideStore (sem PC depois da primeira vez)
1. Siga o guia oficial em sidestore.io para instalar o SideStore
   (primeira instalação usa cabo e AltServer uma única vez).
2. No SideStore, toque em + e escolha o `MuseBrowser.ipa`.
3. A renovação dos 7 dias é feita pelo próprio celular (VPN local
   do SideStore), sem precisar do PC ligado.

## Com Mac + Xcode
Instale o XcodeGen (`brew install xcodegen`), rode `xcodegen` nesta
pasta, abra o projeto no Xcode, entre com seu Apple ID em Signing &
Capabilities e rode no iPhone conectado. Apple ID gratuito expira
em 7 dias; conta Apple Developer (US$ 99/ano) permite TestFlight/
App Store sem expiração.
