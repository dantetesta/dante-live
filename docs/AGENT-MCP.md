# Dante Live por MCP local

## Facebook por API na 0.1.43

O catálogo mantém as 38 ferramentas e os mesmos esquemas. A autenticação da Página e as operações da Meta em andamento também bloqueiam a edição via `canSwitchProfile`. O MCP não oferece login, agendamento, seleção de Página, upload de imagem, início ou encerramento. As respostas não expõem o perfil da Meta, tokens, senhas, a URL de ingestão ou a chave. O teste `Tests/FacebookLiveTests.swift` cobre a trava de edição durante o login.

## Transmissão simultânea na 0.1.42

O contrato mantém as 38 ferramentas. Em `studio_overview`, `live` considera qualquer saída ocupada, inclusive Facebook sozinho ou em reconexão. `canEdit` continua falso na preparação e até a última saída encerrar, além dos demais bloqueios do estúdio. Destinos, servidores, chaves e botões de iniciar ou parar uma live permanecem exclusivos do aplicativo. Os testes de estado em `Tests/LiveSettingsTests.swift` verificam a leitura filtrada e o bloqueio de edição.

## Versão e ativação

O aplicativo e o auxiliar `DanteLiveMCP` trabalham em conjunto. A versão 0.1.42 inclui o auxiliar 1.1.0 com 38 ferramentas. A 0.1.39 oferecia 14. Após atualizar o aplicativo, feche e reabra o cliente MCP e confira `tools/list`. O auxiliar novo sozinho não acrescenta comandos ao aplicativo antigo.

1. Abra **Dante Live → Preferências** e ative **Permitir edição local por IA (MCP)**. Confira se aparece **Conexão local ativa**.
2. Clique em **Copiar configuração MCP**, adicione a configuração ao cliente local e recarregue a conexão. O comando aponta para o executável dentro da instalação em uso.
3. Mantenha o aplicativo aberto. Conceda acesso apenas a clientes de confiança. O cliente pode alterar os projetos locais e configurar os dispositivos autorizados. Desligue a opção para fechar o socket.

A integração usa stdio no cliente e um socket Unix privado do usuário no Mac. A revisão MCP é `2025-11-25`. O app processa os comandos na thread principal. A lista e a validação dos argumentos ficam em `Sources/App/AgentCatalog.swift`. O app revalida cada comando antes de alterar o projeto.

### Correções na 0.1.42

- `source_add` e `source_reuse` confirmam o ID do item recém-inserido. Ao repetir a mesma fonte na mesma cena, use o novo `id` para posicionar a cópia. O `sourceUUID` e os controles da fonte continuam compartilhados.
- `profile_select` segue a recuperação da abertura do app. Quando o motor recusa o projeto atual e aceita a cópia anterior, o arquivo recusado é preservado. Consulte `studio_overview` e `scene_items` depois da troca. Em tela única, a seleção acompanha o programa salvo. No modo estúdio, a prévia pode ser diferente.
- `canEdit` permanece falso enquanto houver sinal de saída em andamento, inclusive durante reconexão e finalização. Permanecem as 38 ferramentas, os parâmetros e as permissões existentes.

## Como preparar uma coleção

1. Consulte `studio_overview`. Confira o perfil ativo, o canvas, a cena selecionada, o programa e `canEdit`. Consulte `profile_list` para obter os IDs locais, sem caminhos de projeto.
2. Use `profile_create` com `name` para abrir um estúdio vazio. Para aproveitar dispositivos, filtros e posições, passe também `copyCurrent` como verdadeiro. A cópia tem projeto próprio. Os arquivos de imagem continuam nos caminhos originais e as contas e preferências de transmissão são globais. `profile_select` salva a coleção atual e abre outra por `profileID`. `profile_rename` recebe esse ID e `newName`. O histórico de desfazer é limpo ao trocar de perfil.
3. Leia `scene_items` antes de editar. Use `offset` e `limit` (1 a 100) e continue com `nextOffset` quando presente. A lista segue a pilha de baixo para cima. Identifique o elemento pelo par cena e ID. Os dados de mixer, máscara e nomes de filtros excluem ajustes privados, caminhos, conteúdo do QR e credenciais.
4. Consulte `source_types` e `source_options` para o Mac em uso. Crie, ajuste e confira os elementos. Fontes assíncronas podem estar aguardando o primeiro quadro. Releia as dimensões antes de posicioná-las.
5. Verifique a coleção salva com `studio_overview` e `scene_items`. A seleção no modo estúdio só altera a prévia. Use `studio_take` com `cut` ou `fade` para aplicar a prévia ao programa local.

## Ferramentas de edição

| Área | Ferramentas e comportamento |
| --- | --- |
| Cenas | `scene_create`, `scene_rename`, `scene_select`, `scene_order`, `scene_duplicate` e `scene_delete`. A duplicação compartilha as fontes. A última cena é preservada. |
| Fontes | `source_add`, `source_update`, `source_reuse` e `source_rename`. Propriedades de uma fonte reutilizada valem em todas as cenas do perfil. Para imagens, informe um arquivo local legível com caminho absoluto. |
| Elementos | `item_transform` altera posição, escala, rotação e recortes. `item_layout` aceita `fit`, `center` ou `native`. Use `item_lock`, `item_visibility`, `item_order` e `item_remove` para a instância na cena. Os índices de ordem começam em zero. |
| Dispositivos | `display_list` fornece o UUID e a resolução de cada tela conectada. Em `source_options`, câmeras autorizadas usam `device` e `device_name`. Microfones autorizados usam `device_id`. `camera_mask` ajusta formato, proporção, arredondamento, zoom e posição do recorte. |
| Áudio | `audio_set` aceita `muted`, `gainDB` de −60 a +26, `syncMS`, `tracks` e `monitoring`. O ganho usa a proteção de pico do mixer. A leitura de `volume` em `scene_items` é linear. |
| Filtros | Consulte `filter_types` antes de `filter_add`, `filter_update` ou `filter_remove`. A máscara da câmera e os filtros internos de ganho e proteção usam seus controles próprios. |
| Estúdio | `studio_mode`, `studio_take`, `studio_undo`, `studio_redo`, `canvas_set` e `studio_panel`. A resolução local usa dimensões pares e 24, 30 ou 60 FPS. As configurações globais de vídeo podem ser reaplicadas ao preparar a transmissão. |

### Monitor, QR Code e visualizador

Para adicionar uma tela, use `source_add` com o tipo `screen_capture`. Em `settings`, forneça `display_uuid` retornado por `display_list`. A captura exige permissão de tela do macOS. As opções booleanas `show_cursor` e `hide_obs` começam ativas. `source_update` também exige o UUID. Se a tela não estiver conectada, consulte a lista novamente. O MCP não enumera títulos de janelas ou aplicativos.

Para adicionar um QR Code, use `dante_qrcode` com `qrType` igual a `url` ou `text` e o conteúdo em `qrValue`. O aplicativo valida o conteúdo e gera a imagem. QR Pix fica no editor nativo.

O visualizador `dante_audio_visualizer` usa como `audioSourceUUID` o `sourceUUID` de um elemento com áudio. Configure `style` entre 0 e 9, `primary` e `secondary` em RGB inteiro, `sensitivity` entre 0,25 e 4 e as dimensões `layoutWidth` e `layoutHeight`. O visualizador não altera o som.

## Limites e segurança

- A leitura permanece disponível durante a live. As edições respeitam os bloqueios do estúdio, incluindo operações de saída, preparação, confirmação pendente, contagem regressiva, atualização, recuperação de projeto e sala de convidados em uso.
- Para retirar uma cena, elemento ou filtro, o pedido exige `confirm` verdadeiro. `profile_request_removal` apenas solicita a confirmação nativa para um perfil adicional inativo. A pessoa precisa confirmar no Mac. O perfil inicial e o ativo são protegidos.
- `studio_panel` solicita a abertura de um painel. Transmitir, encerrar uma transmissão, autorizar contas, enviar mensagens e operar convidados continuam ações da pessoa no aplicativo. Não há execução livre de comandos do motor.
- O socket aceita mensagens de até 64 KiB, incluindo a quebra de linha. Ajustes de fontes e filtros devem ocupar menos de 16 KiB em JSON. O auxiliar entrega respostas válidas em texto e em `structuredContent` mesmo se a soma das duas representações ultrapassar 64 KiB.
