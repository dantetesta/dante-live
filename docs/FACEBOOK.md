# Facebook Live no Dante Live

Abra **Configurações da live → Facebook Live**. Em **Destinos**, selecione **Facebook Live**, **YouTube + Facebook** ou **RTMP + Facebook**. O seletor **Modo** define como o Dante prepara o Facebook. O envio de áudio e vídeo usa RTMPS nos dois casos.

## RTMPS manual

Esta opção continua selecionada para quem atualiza da versão 0.1.42. Abra o [Live Producer](https://www.facebook.com/live/producer/), escolha onde transmitir e selecione o software de transmissão. Cole o servidor e a chave em campos separados. Confira o título, a imagem, o público e o horário no próprio Facebook. Só guarde a chave no Mac se ela for persistente.

## Conta da Página (API)

A integração experimental atende a Páginas. Para perfis, use o modo manual. O instalador é distribuído sem credenciais da Meta. Você precisa do ID público de um aplicativo configurado para o login de desktop ou de um token de Página autorizado.

1. Em [Meus aplicativos da Meta](https://developers.facebook.com/apps/), use um app autorizado para administrar a Página. O login do Dante segue o [fluxo para desktop](https://developers.facebook.com/docs/facebook-login/guides/advanced/manual-flow/). Configure o produto de login compatível com esse fluxo e o retorno da Meta em `https://www.facebook.com/connect/login_success.html`, com resposta do tipo `token`.
2. Confira o acesso à Página e as permissões `pages_show_list`, `pages_read_engagement` e `pages_manage_posts`. O acesso depende das funções da conta, da elegibilidade para transmissões e das permissões concedidas pela Meta ao aplicativo. A disponibilidade para pessoas fora da equipe do app pode exigir análise pela Meta.
3. Selecione **Conta da Página (API)**. Preencha **ID do aplicativo Meta** com o número público, clique em **Conectar com o Facebook** e autorize as Páginas desejadas. Confira o nome e o ID da Página antes de continuar.
4. Como alternativa, em **Avançado → usar token da Página**, valide um token de Página emitido pela Meta. Nunca use o segredo do aplicativo, a senha do Facebook, um token pessoal ou uma chave RTMPS nesse campo. Não encaminhe credenciais por mensagem nem em capturas de tela.
5. O acesso fica em memória por padrão. Se marcar **Guardar acesso à Página no Acesso às Chaves**, na próxima sessão clique em **Retomar acesso salvo**. Para renovar uma autorização expirada, desconecte e entre novamente. Desconectar remove o acesso deste Mac. Para revogar permissões remotas, use o próprio Facebook.

Se a autorização não estiver disponível, você pode voltar ao modo manual. A chave manual fica separada da conta da Página e o Dante nunca troca de destino por conta própria.

## Transmitir agora

Preencha título e descrição, feche as configurações e clique em **Transmitir**. Se também estiver usando o YouTube, selecione a live correspondente. Confira os destinos e o público de cada plataforma. Quando a contagem terminar, o Dante solicita a transmissão à Meta e usa o endereço seguro recebido. A publicação pode ficar visível assim que a Página receber vídeo.

## Agendar com capa

1. Selecione **Agendar evento**. Preencha título, descrição, data e hora. Confira o fuso horário do Mac.
2. Para o anúncio e a sala de espera, use **Escolher capa do anúncio** e selecione um JPEG ou PNG. Para a capa do evento, informe um link HTTPS público e direto da imagem em **Capa do evento**. O Dante não envia seu arquivo a um serviço de hospedagem para gerar um link. A apresentação dessas imagens no Facebook e a miniatura da gravação podem ser diferentes.
3. Clique em **Revisar agendamento**. Confira a Página, o título e o horário antes de confirmar. **Agendar na Página** envia uma solicitação real e o anúncio pode ficar público. Verifique o resultado no Live Producer. O agendamento no YouTube é independente.
4. O Dante guarda o identificador do evento confirmado. Para usar outro evento disponível, abra **Consultar eventos da Página** e selecione o item correto. A lista consulta até 300 lives recentes. **Preparar outra live** limpa a seleção neste Mac e mantém o evento no Facebook.
5. Na hora da live, abra o Dante, confira o evento e confirme a transmissão. O agendamento não liga o Mac nem inicia o envio sozinho. Confira a prévia e a publicação no Live Producer. Ao finalizar, verifique também o encerramento na Página.

Se uma criação ficar sem resposta, consulte a Página antes de tentar novamente. Se a live tiver sido criada, selecione o evento existente. Em **Diagnóstico**, o estado do envio indica se o Dante está entregando o sinal. Confira no Facebook se a transmissão está de fato pública.

## Limites desta versão

O chat integrado continua sendo o do YouTube. A edição e o cancelamento de eventos remotos ficam no Facebook. O MCP não acessa contas, credenciais, capas ou eventos e não controla a transmissão. Login, agendamento e publicação em Páginas reais ainda precisam de validação. Consulte as referências da Meta para [transmitir com a API](https://developers.facebook.com/docs/live-video-api/guides/streaming/) e [criar lives de uma Página](https://developers.facebook.com/docs/graph-api/reference/page/live_videos/).
