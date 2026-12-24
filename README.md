# Casa em dia

PWA em português para tarefas domésticas compartilhadas. Interface estática, Supabase Auth, PostgreSQL com RLS e RPCs, Web Push por Edge Function e agendamento por pg_cron.

## Usar

1. Abra o site e escolha **Criar minha casa online**. A demonstração é local e não grava exemplos no banco.
2. Crie uma conta com e-mail e senha, confirme o e-mail e entre.
3. Crie a casa e adicione os moradores. Compartilhe o código de convite apenas com eles.
4. Cada morador entra com sua conta, escolhe o perfil existente e vincula suas tarefas.
5. No celular, adicione à Tela de Início. Na aba Casa, ative as notificações e faça o teste.

O GitHub Pages é público. Os dados da casa exigem login no Supabase e pertencimento à casa; o código de convite deve ser compartilhado apenas com os moradores. O endereço de produção é https://Rodrigo-Yuji.github.io/casa-em-dia/.

## Telas

- **Hoje:** abre direto na lista de tudo o que é seu no dia (lixo, tarefas, manutenções vencidas e compras), sem nada acima. Com mais de 6 itens a lista fica compacta. O círculo marca como feito; tocar no nome abre os detalhes. Abaixo: tarefas das outras pessoas, feitas e os botões de lixo cheio.
- **Manutenções:** o que precisa de atenção, calendário e lista.
- **Pontos:** pontos, medalhas, uso dos pontos e histórico.
- **Tarefas:** cadastro; tocar numa tarefa edita.
- **Casa:** pessoas, convite, viagens, notificações, conta e casas.

Os controles privados com nome saíram do app em 20/12/2026.

## Divisão de tarefas

Cada tarefa tem seu próprio rodízio, guiado por quem realmente a fez. Quem ainda não fez tem prioridade; depois, quem fez há mais tempo. Empates são resolvidos pela menor carga estimada do dia, menor número de tarefas, preferência inicial e ID estável. Quem cobre outra pessoa avança para o fim da fila daquela tarefa; o responsável mantém sua vez. A distribuição inicial por minutos é planejada separadamente das conclusões: fazer ou cobrir uma tarefa nunca transfere outras tarefas, nem hoje nem nas previsões futuras. O histórico de cada tarefa só altera o rodízio dela. Ausentes são pulados, mantêm sua prioridade ao retornar e não acumulam tarefas atrasadas. Se todos estiverem ausentes, a tarefa fica sem responsável.

A agenda futura simula conclusões pelos responsáveis previstos, por até 366 dias; coberturas e ausências alteram as previsões. Conclusões anteriores preservam o responsável e quem fez. O cliente envia o responsável exibido ao concluir; o banco rejeita uma conclusão se o rodízio tiver mudado, evitando registrar dívida contra a pessoa errada.

Coberturas são compensadas somente pela fila: quem realmente faz vai para o fim do rodízio; quem foi coberto mantém a próxima vez em que estiver disponível. Não existe dívida nem quitação adicional. O histórico preserva a tarefa, a data, o responsável e quem fez, apenas para reconhecer a participação e apoiar conversas. Registros antigos são preservados; não são convertidos em cobranças. Uma pessoa coberta não recebe duas tarefas no dia seguinte; recebe somente a próxima ocorrência da mesma tarefa.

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

## Recorrência a cada X dias

Em Nova tarefa ou Editar tarefa, escolha **A cada X dias** (1 a 365) e a data de começo. As datas seguem essa referência, inclusive ao mudar de mês. Concluir uma tarefa atrasada não desloca o calendário.

## Quem vê

No cadastro, **Todos da casa** (inclui quem entrar depois) ou qualquer conjunto de moradores; quem cria está sempre incluído. Os outros não têm acesso a ela nem pela API. **Quem faz** escolhe, entre quem vê, quem entra no rodízio; quem cria pode ficar de fora. Sem escolha, vale para todos que veem. Quem sai da casa sai da lista (`doers`, em `database/task-doers.sql`). Dá para mudar ao editar: a tarefa e as vinculadas a ela vão juntas, com o histórico, sem tirar nem dar pontos. Viagens marcadas na aba Casa valem também para essas tarefas. No banco, cada conjunto é uma linha de `casa_pair_controls` (coluna `members`), criada por `casa_save_task_for`: `database/task-visibility-members.sql`.

## Tarefa depois de outra

Em Repetição, **Depois de outra tarefa** vincula uma tarefa a uma anterior com as mesmas pessoas em Quem vê, de 0 a 7 dias depois. Ela só aparece quando a anterior é concluída, conta a partir do dia da anterior (se ela foi marcada só depois, vale o dia da tarefa; se foi adiantada, o dia em que foi feita) e continua em Hoje até alguém fazer. **Algumas horas depois** (1 a 48) conta do momento da conclusão: lavou às 22h com 2 horas, vence às 00h do dia seguinte, e a notificação sai nesse horário. Em “No mesmo dia”, se a anterior atrasar, o horário passa a ser o da conclusão (`database/follow-up-hours.sql`). Dá para encadear (lavar → estender → dobrar); o banco impede voltas. Banco: `database/follow-up-tasks.sql`; a regra fica em `casa_private.task_due` e `followDue` (app.js), que precisam continuar iguais.

## Arquivar e excluir tarefas

Na aba Tarefas, toque na tarefa e use **Arquivar** ou **Excluir**. Arquivadas ficam numa seção recolhida; abrir e salvar reativa. Excluir pede confirmação e preserva as realizações anteriores no banco.

## Gerenciar várias casas

Casa → Minhas casas permite criar outra casa, entrar por convite, trocar a casa em uso e definir a casa padrão. A casa padrão é aberta ao iniciar o aplicativo. Cada casa conserva seus próprios moradores, tarefas e controles privados. Uma conta pode pertencer a várias casas, com um perfil por casa.

Para entrar na casa de outra pessoa após criar uma casa por engano: use Entrar por convite, cole o código recebido e, se seu nome já existir, vincule esse perfil. A opção Tornar esta casa a minha padrão vem marcada. Depois você pode excluir a casa criada por engano, sem precisar apagar sua conta.

Só o responsável pode renomear ou excluir uma casa. Excluir pede que ele digite o nome exato e apaga todos os dados dessa casa, inclusive controles privados, para todos os moradores. Outros moradores podem sair da casa; seus perfis e históricos são preservados, mas eles perdem o acesso e deixam de participar do rodízio. Ao entrar novamente, o perfil anterior é reativado. As notificações identificam a casa para abrir o contexto correto.

## Logout e remoção de moradores

O botão Sair da conta está disponível mesmo sem casa, na tela vazia e no formulário de criação/entrada. O logout local não depende da resposta da rede nem da inicialização das notificações. Respostas vazias bem-sucedidas de RPCs (como exclusões e ações sem retorno) são aceitas, evitando erro de JSON após uma operação já concluída.

Na aba Casa, o responsável da casa pode remover outro morador ou um perfil ainda sem conta vinculada. O perfil e o histórico são preservados, mas ele deixa de participar do rodízio e perde o acesso aos dados e controles privados daquela casa. A remoção renova o convite para impedir reentrada com o código antigo. Outras casas da pessoa permanecem intactas. Quando o criador de um controle privado é removido, o outro participante ativo com conta vinculada passa a gerenciá-lo. O responsável não pode remover a si próprio.

## Instruções das tarefas

O campo opcional **Como fazer** aceita até 5.000 caracteres e aparece ao tocar na tarefa, como texto simples com quebras de linha.

## Avisos pelo WhatsApp

**Fora do app por enquanto:** o CallMeBot gratuito está lotado, então a tela de Configurações mostra só as notificações do próprio app. O código abaixo continua no servidor.

Em Configurações → WhatsApp, cada morador cadastra o próprio número e a chave gratuita do [CallMeBot](https://www.callmebot.com/blog/free-api-whatsapp-messages/) (uma vez: salvar o contato do robô e mandar `I allow callmebot to send me messages`). O botão **Enviar teste** confirma a configuração (no máximo um teste por minuto).

Para não virar spam, cada pessoa recebe no máximo duas mensagens por dia:

- **Resumo da manhã** (padrão 08:00, ajustável entre 08:00 e 12:00): as tarefas do dia ainda não feitas, da casa e dos controles privados. Sem tarefas, nada é enviado.
- **Lembrete da noite** (padrão 20:00, ajustável entre 17:00 e 21:30): só as tarefas cujo horário já passou e que não foram marcadas. Se está tudo feito, nada é enviado.

Nada sai entre 22h e 8h. O envio usa o mesmo agendador de 1 minuto da Edge Function `casa-reminders`, com registro por pessoa/tipo/dia para nunca repetir, até três tentativas e espaçamento entre mensagens. Número e chave ficam em `casa_private.whatsapp_contacts`, acessíveis apenas pelas funções do servidor; o aplicativo só mostra os 4 últimos dígitos. SQL aplicado: `database/whatsapp-reminders.sql`. O CallMeBot gratuito é para uso pessoal e pode ficar temporariamente lotado para novas ativações.

## Aviso “Lixo cheio!”

Na tela Hoje, **Cozinha** ou **Banheiro** avisa uma pessoa por vez, começando por quem tirou menos lixo nos últimos 30 dias. Como o app não sabe quem está fora de casa:

- sem resposta em **20 minutos**, o aviso passa sozinho para a próxima pessoa (job `casa-alert-rotate`, a cada minuto, das 8h às 22h);
- qualquer pessoa pode tocar em **Não está em casa** para passar na hora;
- quem foi pulado vai para o fim da fila do lixo nas 4 horas seguintes;
- **Eu vou tirar** confirma e para o repasse;
- se ninguém responder, o aviso fica no topo para todos: quem chegar primeiro tira.

Notificações só saem entre 8h e 22h. Banco: `database/trash-alert-auto-pass.sql`.

## Tarefa adiável

No cadastro, **Dá para adiar?** (padrão: Não). Com Sim, quem está na vez vê **Adiar** em Hoje e escolhe um dia, em até 60 dias. Só aquela vez muda de dia: a repetição não muda, a vez, o lembrete e a conclusão seguem o dia novo, e se a tarefa já aparece nesse dia ela aparece uma vez só. Vale também para tarefas privadas e vinculadas. Só quem adiou troca o dia ou desfaz. Banco: `database/postpone-tasks.sql` (`postponable`, `casa_postponements`, `casa_pair_postponements`); `scheduled()` em app.js é igual a `casa_private.task_due`.

## Sem escala: "Hoje não dá"

Não há escala de trabalho para manter. Todo mundo entra no rodízio todo dia. Quem não puder fazer uma tarefa toca em **Não dá** (até 7 dias à frente): a tarefa vai para o próximo do rodízio, sem precisar explicar, e a vez volta para quem passou na próxima ocorrência. Quem está em casa também pode passar por outra pessoa: tocando na tarefa, **[Nome] não pode** (e **[Nome] pode** para voltar atrás; `database/pass-for-someone.sql`). Dá para desfazer enquanto ninguém fez. Só a tarefa passada muda de mão; as outras do dia continuam iguais. Viagens e dias fora continuam em **Casa → Vai viajar**. Banco: `database/simple-rotation-and-maintenance.sql` (as tabelas da antiga escala ficam no banco, mas não são mais usadas).

## Manutenções

Aba **Manutenções** para o que volta de tempos em tempos, em casa, no carro ou na moto (filtro de água, escova do robô aspirador, troca de óleo…). Cada uma tem:
- nome, ícone (escolhido numa grade) e categoria (Casa, Carro, Moto, Outros);
- a cada N dias, semanas ou meses, e a data do primeiro vencimento;
- **quem faz**: rodízio entre todos (quem fez há mais tempo) ou **Sempre** uma pessoa fixa;
- **aviso para comprar** (opcional): o que comprar e quantos dias antes. Aparece como tarefa “Comprar …” em **Hoje** de quem vai fazer, com notificação, até marcar **Já comprei**;
- anotações (passo a passo, km da última troca, modelo do filtro…).

A tela tem um **calendário** do mês (com setas para trocar de mês) mostrando, em cada dia, o que vence, o que está atrasado, a previsão das próximas vezes, os avisos de compra e o que foi feito. Tocar num dia mostra os detalhes. Há também a visão em **lista**, separada por categoria.

A próxima data conta a partir da última vez feita (ou da data do primeiro vencimento). **Adiar** empurra o vencimento para um dia escolhido, sem atraso nem aviso até lá. **Feito hoje** ou **Fiz outro dia** (até 60 dias atrás); quem fez pode desfazer em até 7 dias. É só para controle: não vale pontos nem medalhas. O responsável recebe uma notificação quando vence e quando começa o aviso de compra (entre 9h e 21h). Banco: `database/simple-rotation-and-maintenance.sql` e `database/maintenance-calendar-and-postpone.sql`.

## Desfazer pela mensagem

Depois de **Feito**, **Hoje não dá**, manutenção feita ou adiada, **Já comprei**, lixo tirado e ausência registrada, a mensagem de confirmação traz um botão **Desfazer** por 8 segundos.

## Pontos e medalhas

- Cada tarefa vale 1 ponto a cada 10 minutos estimados (1 a 10); fazer a de outra pessoa dá +1; lixo cheio vale 1. Manutenções, tarefas privadas e tarefas com “Quem faz” restrito a algumas pessoas não valem pontos.
- **Usar pontos:** isenção de uma tarefa (2× os pontos, mínimo 4), dia de folga (2× os pontos do dia, mínimo 10) ou prêmios criados pela casa. Dá para desfazer em até 24 horas. O servidor confere o saldo.
- 64 medalhas calculadas pelo histórico. Em dias seguidos, dias sem tarefa da casa para a pessoa ou de viagem são pulados. Sem placar e sem prêmio em dinheiro.

## Modo noturno

Botão na aba Casa. Segue o tema do aparelho na primeira vez. As cores ficam em variáveis CSS no começo do `style.css` (`:root` e `[data-theme=dark]`).

## App Android

O APK (projeto local `casa-em-dia-android`) abre este site em tela própria, sem o Chrome, e expõe `window.CasaApp`: `pushGet()`, `pushEnable(chave)`, `pushDisable()`, `copy(texto)` e `bars(escuro)`. O site responde por `casaPush(assinatura, erro)` e `casaBack()`. Os avisos usam as mesmas assinaturas Web Push, então o servidor não muda. Mudou um desses nomes? O APK precisa ser refeito.

### Atualizações do app e horário de silêncio

- `android.json` diz a última versão do APK (`version` = versionCode) e o link em GitHub Releases (`releases/latest/download/Casa-em-dia.apk`). Ao publicar um APK novo: criar a release com o arquivo `Casa-em-dia.apk` e subir o número em `android.json`. O app 2.0 não tem `CasaApp.version()` e conta como 3.
- Horário de silêncio (`casa_members.quiet_start/quiet_end`, padrão 23:00–08:00, nulo = desligado): lembretes de tarefa que cairiam nele saem no fim do intervalo (`casa_private.quiet_send_at`, igual a `quietSendAt` em app.js). Lixo cheio (8h–22h) e manutenções (9h–21h) já têm horário fixo.
