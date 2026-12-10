# Casa em dia

PWA em português para tarefas domésticas compartilhadas. Interface estática, Supabase Auth, PostgreSQL com RLS e RPCs, Web Push por Edge Function e agendamento por pg_cron.

## Usar

1. Abra o site e escolha **Criar minha casa online**. A demonstração é local e não grava exemplos no banco.
2. Crie uma conta com e-mail e senha, confirme o e-mail e entre.
3. Crie a casa e adicione os moradores. Compartilhe o código de convite apenas com eles.
4. Cada morador entra com sua conta, escolhe o perfil existente e vincula suas tarefas.
5. No celular, adicione à Tela de Início. Em Configurações, ative as notificações e faça o teste.

O GitHub Pages é público. Os dados da casa exigem login no Supabase e pertencimento à casa; o código de convite deve ser compartilhado apenas com os moradores. O endereço de produção é https://Rodrigo-Yuji.github.io/casa-em-dia/.

## Divisão de tarefas

Cada tarefa tem seu próprio rodízio, guiado por quem realmente a fez. Quem ainda não fez tem prioridade; depois, quem fez há mais tempo. Empates são resolvidos pela menor carga estimada do dia, menor número de tarefas, preferência inicial e ID estável. Quem cobre outra pessoa avança para o fim da fila daquela tarefa; o responsável mantém sua vez. A distribuição inicial por minutos é planejada separadamente das conclusões: fazer ou cobrir uma tarefa nunca transfere outras tarefas, nem hoje nem nas previsões futuras. O histórico de cada tarefa só altera o rodízio dela. Ausentes são pulados, mantêm sua prioridade ao retornar e não acumulam tarefas atrasadas. Se todos estiverem ausentes, a tarefa fica sem responsável.

A agenda futura simula conclusões pelos responsáveis previstos, por até 366 dias; coberturas e ausências alteram as previsões. Conclusões anteriores preservam o responsável e quem fez. O cliente envia o responsável exibido ao concluir; o banco rejeita uma conclusão se o rodízio tiver mudado, evitando registrar dívida contra a pessoa errada.

Coberturas são compensadas somente pela fila: quem realmente faz vai para o fim do rodízio; quem foi coberto mantém a próxima vez em que estiver disponível. Não existe dívida nem quitação adicional. O histórico preserva a tarefa, a data, o responsável e quem fez, apenas para reconhecer a participação e apoiar conversas. Registros antigos são preservados; não são convertidos em cobranças. Uma pessoa coberta não recebe duas tarefas no dia seguinte; recebe somente a próxima ocorrência da mesma tarefa.

As tarefas têm uma cor por morador (também identificadas pelo nome, sem depender apenas da cor), marcação de “Minha tarefa” e filtros com o nome de todos os moradores. A paleta é compartilhada e determinada pela ordem dos moradores da casa. “Cadastrar tarefas” é o catálogo de cadastros, com recorrências e abas separadas para tarefas recorrentes e de único dia; inclui filtro de ativas/arquivadas. O perfil do usuário abre Configurações.

## Cadastro e e-mail

O aplicativo possui cadastro, login, tratamento do retorno de confirmação e solicitação de reenvio. A confirmação depende da configuração do Auth no Supabase e da entrega do provedor de e-mail. O sucesso de uma solicitação não comprova entrega. Configure o Site URL e os Redirect URLs com a origem publicada e use SMTP próprio para os moradores. Não foram desativadas confirmações nem confirmadas contas manualmente.

## Notificações e offline

O servidor verifica tarefas a cada minuto, considerando o fuso da casa (America/Sao_Paulo), a redistribuição por ausência e os horários. Envia uma vez por tarefa/data/dispositivo, com até três tentativas no intervalo de 15 minutos após o horário. Não recupera alertas de mais de 15 minutos atrás. Cada morador deve vincular sua conta e ativar notificações em cada aparelho.

No iPhone, Web Push exige iOS 16.4+ e abertura pelo ícone adicionado à Tela de Início. Foco, permissões, rede e decisões do sistema podem atrasar ou silenciar notificações. Web Push não equivale a um alarme de despertador e não garante som nem horário exato.

O service worker guarda os arquivos do aplicativo. Um cache por usuário permite consultar os últimos dados sincronizados sem conexão. Alterações online só são confirmadas depois da resposta do Supabase; não há fila de gravações offline. A demonstração usa armazenamento local separado. Nunca há fallback silencioso de uma gravação online para uma gravação local.

## Segurança

As tabelas públicas têm RLS e apenas leitura restrita à própria casa. As alterações passam por RPCs com escopo de casa e identidade autenticada. As chaves privadas VAPID e o segredo do agendador estão exclusivamente no schema privado do banco. A Edge Function autentica o agendador por segredo e os testes por Supabase Auth; seu verificador de JWT de gateway está desligado para permitir o agendador, com autenticação dentro da função. Nenhuma chave service_role está no cliente ou no repositório.

## Verificação

- `node --check app.js`
- `node --check sw.js`
- `node tests/client.cjs`
- `tests/database.sql` e `tests/task-isolation.sql`: cenários transacionais com rollback, sem dados de teste persistidos.

Os arquivos SQL em database/ são o histórico aplicado, em ordem: schema.sql, redistribution.sql, push.sql, reminder-schedule.sql, assignment-fix.sql, rotation-and-specific-favors.sql, validate-current-responsibility.sql, rotation-indexes.sql, rotation-without-extra-debt.sql, isolate-task-rotation.sql. Não reaplicar em banco já migrado. As chaves de push foram provisionadas separadamente, sem incluir valores secretos no código.

## Recorrência a cada X dias e controles privados

Em Nova tarefa ou Editar tarefa, escolha **A cada X dias**, informe o intervalo de 1 a 365 e a data **Começando a partir de**. As datas seguem essa referência, inclusive ao mudar de mês. Concluir uma tarefa atrasada não desloca o calendário.

Use **＋ Controle privado** no seletor Controle para criar um espaço entre você e outro morador já cadastrado. Só esses dois participantes veem as tarefas, ausências e histórico desse espaço. A pessoa selecionada acessa o controle pela própria conta vinculada à casa; não é enviado convite por e-mail. O rodízio desse controle não altera a carga ou a sequência da casa inteira. Ausências registradas no controle privado valem somente nele. As tarefas da casa e dos controles privados aparecem juntas em Meu dia, no catálogo e no histórico, com etiquetas que identificam sua visibilidade e os participantes. Não é preciso alternar de controle. Ao criar uma tarefa, escolha explicitamente quem pode vê-la; a visibilidade de uma tarefa existente é preservada ao editar.

Os testes SQL de autorização incluem tentativas de leitura e alteração por um terceiro usuário, inclusive acesso direto às tabelas com RLS. As tabelas dos controles privados são separadas das tabelas da casa.

## Gestão de controles e tarefas

Em Pessoas e ausências, a seção Controles privados fica antes de Convide quem mora com você. Crie um controle para Só eu ou para você e outro morador. O criador pode renomear ou excluir o controle. Os participantes ficam fixos para não expor um histórico existente a uma pessoa nova. Excluir um controle exige confirmação e apaga suas tarefas, ausências e histórico; a casa e os outros controles permanecem intactos.

No catálogo Todas as tarefas, Arquivadas é uma seção recolhida por padrão dentro de cada categoria. É possível reativar, editar e excluir uma tarefa arquivada. Excluir uma tarefa exige confirmação, remove-a da rotina e das listas e preserva as realizações anteriores no histórico. O banco guarda uma marca de exclusão para impedir reativação acidental pelo aplicativo.

## Gerenciar várias casas

Configurações → Gerenciar casas permite criar outra casa, entrar por convite, trocar a casa em uso e definir a casa padrão. A casa padrão é aberta ao iniciar o aplicativo. Cada casa conserva seus próprios moradores, tarefas e controles privados. Uma conta pode pertencer a várias casas, com um perfil por casa.

Para entrar na casa de outra pessoa após criar uma casa por engano: use Entrar por convite, cole o código recebido e, se seu nome já existir, vincule esse perfil. A opção Tornar esta casa a minha padrão vem marcada. Depois você pode excluir a casa criada por engano, sem precisar apagar sua conta.

Só o responsável pode renomear ou excluir uma casa. Excluir pede que ele digite o nome exato e apaga todos os dados dessa casa, inclusive controles privados, para todos os moradores. Outros moradores podem sair da casa; seus perfis e históricos são preservados, mas eles perdem o acesso e deixam de participar do rodízio. Ao entrar novamente, o perfil anterior é reativado. As notificações identificam a casa para abrir o contexto correto.

## Logout e remoção de moradores

O botão Sair da conta está disponível mesmo sem casa, na tela vazia e no formulário de criação/entrada. O logout local não depende da resposta da rede nem da inicialização das notificações. Respostas vazias bem-sucedidas de RPCs (como exclusões e ações sem retorno) são aceitas, evitando erro de JSON após uma operação já concluída.

Em Pessoas e ausências, o responsável da casa pode remover outro morador ou um perfil ainda sem conta vinculada. O perfil e o histórico são preservados, mas ele deixa de participar do rodízio e perde o acesso aos dados e controles privados daquela casa. A remoção renova o convite para impedir reentrada com o código antigo. Outras casas da pessoa permanecem intactas. Quando o criador de um controle privado é removido, o outro participante ativo com conta vinculada passa a gerenciá-lo. O responsável não pode remover a si próprio.

## Instruções das tarefas

Nova tarefa e Editar tarefa possuem o campo opcional O que deve ser feito?, com até 5.000 caracteres. Os cartões do dia e do catálogo têm o botão O que deve ser feito para abrir as instruções em uma janela, sem precisar editar a tarefa. O texto é exibido como texto simples, preservando quebras de linha, e segue as mesmas permissões da tarefa. Tarefas sem descrição mostram uma mensagem indicando que nenhuma instrução foi adicionada.

## Avisos pelo WhatsApp

**Fora do app por enquanto:** o CallMeBot gratuito está lotado, então a tela de Configurações mostra só as notificações do próprio app. O código abaixo continua no servidor.

Em Configurações → WhatsApp, cada morador cadastra o próprio número e a chave gratuita do [CallMeBot](https://www.callmebot.com/blog/free-api-whatsapp-messages/) (uma vez: salvar o contato do robô e mandar `I allow callmebot to send me messages`). O botão **Enviar teste** confirma a configuração (no máximo um teste por minuto).

Para não virar spam, cada pessoa recebe no máximo duas mensagens por dia:

- **Resumo da manhã** (padrão 08:00, ajustável entre 08:00 e 12:00): as tarefas do dia ainda não feitas, da casa e dos controles privados. Sem tarefas, nada é enviado.
- **Lembrete da noite** (padrão 20:00, ajustável entre 17:00 e 21:30): só as tarefas cujo horário já passou e que não foram marcadas. Se está tudo feito, nada é enviado.

Nada sai entre 22h e 8h. O envio usa o mesmo agendador de 1 minuto da Edge Function `casa-reminders`, com registro por pessoa/tipo/dia para nunca repetir, até três tentativas e espaçamento entre mensagens. Número e chave ficam em `casa_private.whatsapp_contacts`, acessíveis apenas pelas funções do servidor; o aplicativo só mostra os 4 últimos dígitos. SQL aplicado: `database/whatsapp-reminders.sql`. O CallMeBot gratuito é para uso pessoal e pode ficar temporariamente lotado para novas ativações.

## Aviso “Lixo cheio!”

Em Meu dia há dois botões: **Lixo da cozinha cheio!** e **Lixo do banheiro cheio!**. O app escolhe a vez entre quem não está ausente, priorizando quem tirou menos lixo nos últimos 30 dias (cozinha e banheiro contam juntos), evitando quem já está com o outro lixo aberto e quem tirou por último aquele mesmo lixo. Cada lixo tem no máximo um aviso aberto; cliques repetidos não criam outro. Quem marcou “Já tirei” pode **desfazer** em até 24 horas, e quem avisou por engano pode **cancelar** o aviso. Banco: `database/trash-kinds.sql` e `database/trash-undo.sql`.

A pessoa da vez recebe uma notificação no celular e, se configurou, uma mensagem no WhatsApp (uma única vez, em até 1 minuto; avisos entre 22h e 8h esperam até as 8h). Quem apertou e foi escolhido não recebe aviso de si mesmo. No cartão: **Já tirei** (qualquer pessoa), **Deixa que eu tiro** (assume a vez) e **Não posso agora, passar** (a vez vai para a próxima pessoa disponível, que é avisada). SQL aplicado: `database/trash-alerts.sql`.

## Sem escala: "Hoje não dá"

Não há escala de trabalho para manter. Todo mundo entra no rodízio todo dia. Quem não puder fazer uma tarefa toca em **Hoje não dá** (até 7 dias à frente): a tarefa vai para o próximo do rodízio, sem precisar explicar, quem fizer ganha os pontos, e a vez volta para quem passou na próxima ocorrência. Dá para desfazer enquanto ninguém fez. Só a tarefa passada muda de mão; as outras do dia continuam iguais. Viagens e dias fora continuam em **Pessoas → Vai ficar fora**. Banco: `database/simple-rotation-and-maintenance.sql` (as tabelas da antiga escala ficam no banco, mas não são mais usadas).

## Manutenções

Aba **Manutenções** para o que volta de tempos em tempos, em casa, no carro ou na moto (filtro de água, escova do robô aspirador, troca de óleo…). Cada uma tem:
- nome, ícone (escolhido numa grade) e categoria (Casa, Carro, Moto, Outros);
- a cada N dias, semanas ou meses, e a data do primeiro vencimento;
- **quem faz**: rodízio entre todos (quem fez há mais tempo) ou **Sempre** uma pessoa fixa;
- **aviso para comprar** (opcional): o que comprar e quantos dias antes. Aparece como tarefa “Comprar …” em **Meu dia** de quem vai fazer (também ao navegar para dias futuros), com notificação, até marcar **Já comprei**;
- anotações (passo a passo, km da última troca, modelo do filtro…).

A tela tem um **calendário** do mês (com setas para trocar de mês) mostrando, em cada dia, o que vence, o que está atrasado, a previsão das próximas vezes, os avisos de compra e o que foi feito. Tocar num dia mostra os detalhes. Há também a visão em **lista**, separada por categoria, e um filtro por categoria.

A próxima data conta a partir da última vez feita (ou da data do primeiro vencimento). **Adiar** empurra o vencimento para um dia escolhido, sem atraso nem aviso até lá. **Feito hoje** ou **Fiz outro dia** (até 60 dias atrás); quem fez pode desfazer em até 7 dias. É só para controle: não vale pontos nem medalhas. O responsável recebe uma notificação quando vence e quando começa o aviso de compra (entre 9h e 21h). Banco: `database/simple-rotation-and-maintenance.sql` e `database/maintenance-calendar-and-postpone.sql`.

## Desfazer pela mensagem

Depois de **Feito**, **Hoje não dá**, **Adiar**, manutenção feita ou adiada, **Já comprei**, lixo tirado, uso de pontos (isenção ou folga) e ausência registrada, a mensagem de confirmação traz um botão **Desfazer** por 8 segundos.

## Adiar tarefa

Em **Meu dia**, cada tarefa sua tem **Adiar**: escolha o dia (até 60 dias). Ela continua sendo sua, sai do dia original e aparece no dia escolhido, com lembrete no horário dela. Dá para desfazer. Diferente do “Hoje não dá”, ninguém mais assume.

## Pontos e medalhas

- Mostra os pontos de cada pessoa (saldo para usar e nível), sem placar e sem prêmio em dinheiro.
- Cada tarefa vale 1 ponto a cada 10 minutos estimados (de 1 a 10); fazer a tarefa de outra pessoa dá +1; tirar o lixo cheio vale 2 (3 se for em até 1 hora); manutenções não valem pontos. Controles privados não contam pontos.
- **Usar pontos:** isenção de uma tarefa (2× os pontos da tarefa, mínimo 4) ou dia de folga (2× os pontos das suas tarefas no dia, mínimo 10). Diferente do “Hoje não dá”, aqui a vez é pulada de verdade, sem devolver. Dá para desfazer em até 24 horas, antes do dia. O servidor confere o saldo e se alguém mais pode assumir.
- **64 medalhas** baseadas no histórico: quantidade de tarefas, dias seguidos, pontos, coberturas, horários (antes das 7h, depois das 22h), fins de semana, variedade, pontualidade, tipos de tarefa (banheiro, louça, roupa, pets, plantas…), lixo e uso de pontos.
- O histórico de cuidados (quem fez o quê) e os pontos usados ficam na mesma tela.

## Modo noturno

Botão 🌙/☀️ no topo. Segue o tema do aparelho na primeira vez. As cores ficam em variáveis CSS no começo do `style.css` (`:root` e `[data-theme=dark]`).
