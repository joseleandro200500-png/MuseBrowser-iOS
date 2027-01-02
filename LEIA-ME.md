# Muse Browser para iOS — 1.20.17

Projeto Swift/SwiftUI + WKWebView, bundle `br.com.muse.browser`.

**Honestidade sobre limites do iOS:**
- O motor é o **WebKit** do sistema — a Apple não permite Chromium nem
  outro motor no iPhone.
- **Sem extensões do Chrome** (DANFe etc. não existem no iOS).
- Instalar fora da App Store exige **iLoader/AltStore/SideStore** com seu
  Apple ID, ou conta de desenvolvedor Apple.

## O que tem nesta versão
- Guias múltiplas, modo anônimo, barra de endereço inteligente
  (pesquisa no Google quando não é endereço).
- Favoritos, histórico (200 itens) e downloads básicos, salvos no
  aparelho; arquivos baixados vão para Documentos/Downloads do app.
- **Bloqueador de anúncios embutido** (`WKContentRuleList`), ligado
  por padrão, com botão liga/desliga no menu ⋮:
  - ~281,5 mil domínios de anúncio/rastreio (EasyList/EasyPrivacy/
    AdGuard, listas compiladas em 2026-12-27, as mesmas do Windows/Android 1.20.10), divididos em 6 listas
    de ~47 mil regras para ficar abaixo do limite do WebKit, mais
    ~13,8 mil regras de endereço (disparam também em primeira parte,
    ex.: youtube.com/pagead/) e ~15,8 mil seletores cosméticos.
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
   (é assim mesmo; quem assina é o iLoader/AltStore/SideStore com seu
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

## Instalar com iLoader (Windows)
1. Instale o **iLoader** no PC e conecte o iPhone no cabo (confie no computador).
2. Abra o iLoader, entre com **seu Apple ID digitado só no iLoader**
   (nunca passe a senha por chat) e escolha o `MuseBrowser.ipa`.
3. No iPhone: **Ajustes → Geral → VPN e Gerenciamento de Dispositivo**
   → confie no seu Apple ID.
4. Apple ID gratuito: o app vale **7 dias** e depois precisa reinstalar/
   renovar pelo iLoader; limite da Apple de 3 apps sideloaded por vez
   (o próprio iLoader/AltStore conta). Conta Apple Developer paga
   (US$ 99/ano) vale 1 ano.

## Novidades 1.20.17
- Opção para **desativar o Liquid Glass** no menu ⋮
  ("Liquid Glass: ligado/desligado"), a pedido do Leandro.
  Desligado, a barra de endereço, a linha de ícones, os atalhos da
  tela inicial, o aviso de erro e os cartões de guia usam fundo
  **sólido opaco** (legível sobre qualquer página) em vez do
  material translúcido. A escolha fica salva no aparelho e vale
  nas próximas aberturas; ligar de volta é no mesmo menu.

## Novidades 1.20.16
- Barra inferior não cobre mais o rodapé da página: inset inferior
  maior (160 pt retrato / 88 paisagem, era 124/64) e área segura
  própria do WebView — o valor vira o `env(safe-area-inset-bottom)`
  da página, então rodapé fixo do site (botão/chat grudado embaixo)
  sobe para cima das cápsulas de vidro. Conteúdo rolável também
  ganha o respiro para passar acima da barra.
- Microfone/câmera de site com permissão explícita: o pedido do
  site (ex.: microfone da pesquisa do Google) agora confere a
  permissão do app no iOS, pede ao sistema se ainda não foi
  perguntado (`AVCaptureDevice.requestAccess`) e concede ao WebKit
  (`WKUIDelegate.requestMediaCapturePermission` com `.grant`) em vez
  de só `.prompt`, que morria em silêncio. Captura só em HTTPS ou
  aparelho local; sessão de áudio em modo gravar+alto-falante ao
  conceder o microfone. Se o acesso estiver negado nos Ajustes,
  aparece aviso visível dizendo onde reativar
  (Ajustes → Muse Browser → Microfone/Câmera).
- Descrições de câmera/microfone no Info.plist mais claras, citando
  o uso (pesquisa por voz/videochamada) e que só com permissão.
- Limite honesto: se um botão de voz específico continuar mudo
  mesmo com a permissão concedida, pode ser a API de reconhecimento
  de fala da página (`SpeechRecognition`), que o WKWebView não
  expõe como o Safari — aí é limite do motor permitido no iOS, e o
  caminho é mandar vídeo do toque para confirmar.

## Novidades 1.20.15
- Sem mudança de comportamento: rebuild limpo (versão 1.20.15/1215).
- Motivo: instalação da 1.20.14 pelo AltStore falhou com
  `AltServer.ServerError 2005` — "The data couldn't be read because
  it isn't in the correct format". Diagnóstico conferido arquivo a
  arquivo: o IPA da 1.20.14 está íntegro (zip válido, CRC ok) e o
  `Info.plist`/estrutura são idênticos aos da 1.20.13, mudando só
  versão e binário. O erro 2005 é do **AltServer no PC**: ele recebe
  uma página HTML da Apple no login do Apple ID e tenta ler como
  plist — acontece com AltServer desatualizado, não é defeito do IPA
  (o erro de IPA inválido do AltServer seria o 2007).
- Para instalar: **atualize o AltServer** no PC para a versão mais
  nova de altstore.io, deixe o iPhone **fora do modo avião**, na
  mesma rede Wi-Fi do PC (ou no cabo), e tente de novo. Se continuar,
  instale pelo **iLoader**, que já funcionou neste aparelho
  (Apple ID digitado só no iLoader).

## Novidades 1.20.14
- Análise de código/layout da 1.20.13 aplicada por inteiro:
  - Erro de navegação e "tentar de novo" agora são por guia; fechar
    ou trocar de guia não herda URL/erro da guia anterior, e guia
    ativa é acessada com guarda de índice (sem crash por índice).
  - Link POST (login, checkout, formulário) não é mais cancelado e
    recarregado: o truque anti-universal-link vale só para GET/HEAD.
  - Bloqueador: desligar durante a compilação das listas não é mais
    desfeito quando ela termina; callbacks na thread principal;
    versão das regras centralizada (listas iguais às da 1.20.13,
    sem recompilar na atualização). Ligar/desligar recarrega só a
    guia ativa com página real, não todas as guias.
  - Tela inicial nativa em SwiftUI (vidro real, abertura instantânea):
    acabou o HTML com `https://inicio.muse/` sujando barra e
    histórico e quebrando o Voltar.
  - Modo seguro sem falso positivo: ir para segundo plano
    normalmente marca a abertura como estável.
  - Endereço com acento (ex.: `ação.com.br`) não falha mais em
    silêncio; salvar favoritos/histórico/downloads fora da thread
    principal; limpar dados também zera erros/tentativas pendentes.
  - Layout: rodapé do site rola para cima da barra flutuante
    (inset inferior); com teclado aberto a linha de ícones some e
    aparecem limpar/Cancelar; guia anônima destacada em roxo com
    olho cortado; escudo indica bloqueador ligado/pausado; linha de
    progresso, botão parar durante o carregamento e voltar/avançar
    desabilitados sem histórico; paisagem em uma linha só.
  - Folhas: fechar cada guia no próprio cartão e "Nova guia" na
    barra superior; favoritos/histórico com domínio, busca, estado
    vazio e deslizar para excluir; download concluído pode ser
    aberto/compartilhado e excluído deslizando (apaga o arquivo).
- Fora declarado: leitura inicial de favoritos/histórico/downloads
  continua síncrona na abertura (arquivos pequenos; assíncrono
  mostraria listas vazias por um instante). Atualização automática
  continua impossível fora da App Store: reinstalar por cima pelo
  iLoader (Apple ID digitado só no iLoader).

## Novidades 1.20.13
- Barra inteligente corrige endereço de rede local: digitar
  `10.0.0.1` (ou `192.168.x.x`, `localhost`, `*.local`, nome com
  porta) agora abre `http://10.0.0.1`. Antes virava `https://` e a
  navegação falhava em silêncio, ficando na tela inicial.
- `Info.plist` com `NSAllowsLocalNetworking` (HTTP liberado só na
  rede local; site público continua exigindo HTTPS pelo ATS) e
  descrição de permissão de Rede Local — o iOS pode pedir essa
  permissão na primeira abertura de um endereço local; se negar,
  reative em Ajustes → Muse Browser → Rede Local.
- Falha de navegação mostra aviso visível com o motivo em português
  (sem resposta, endereço não encontrado, certificado recusado…)
  e botão "Tentar de novo", em vez de ficar na tela inicial calado.
  A barra passa a mostrar o endereço de verdade que está abrindo.

## Novidades 1.20.12 (estável)
- Abertura reforçada (relato de abrir e fechar sozinho): o bloqueador
  agora reaproveita as listas já compiladas no cache do WebKit em vez
  de reler ~41 MB de JSON e recompilar tudo a cada abertura; na
  primeira instalação a leitura/compilação é assíncrona, fora da
  thread principal, sem travar a primeira tela.
- Modo seguro automático: se uma abertura não estabilizar, na
  seguinte o bloqueador fica pausado só naquela sessão (aviso no
  menu ⋮) para quebrar ciclo de crash; ligar/desligar no menu
  reaplica na hora.
- Descrições de uso de câmera/microfone/localização/fotos no
  Info.plist e pedido de permissão do sistema para câmera/microfone
  de sites (sem isso o iOS pode derrubar o app quando um site pede).
- Guardas de índice de guia e de pasta de documentos.
- Layout Safari-style, bloqueador e segurança da 1.20.11 mantidos.
- Se mesmo assim abrir e fechar na hora, o mais provável é a
  assinatura gratuita vencida/revogada: reinstale por cima pelo
  iLoader (Apple ID digitado só no iLoader).

## Novidades 1.20.10
- Versão alinhada com Windows/Android 1.20.10.
- Bloqueador com as listas atuais (281.490 hosts em 6 listas +
  13.813 regras de endereço + cosmético), googlevideo/ytimg/ggpht
  nunca bloqueados.
- Liquid Glass leve: barra em material translúcido nativo
  (ultraThinMaterial), endereço em cápsula de vidro, tela inicial
  com cartões de vidro. Ícone do app incluído.

## Novidades 1.20.10
- Correção: toque nos atalhos da tela inicial (e em qualquer link
  http/https) navega dentro do Muse Browser, na mesma guia — o iOS
  não abre mais o app externo (Google/YouTube/Instagram...) via
  universal link. Só esquemas externos reais (tel:, mailto:, sms:)
  saem do navegador, e com confirmação.
