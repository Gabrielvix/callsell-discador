# CallSell Discador

Correções de desempenho e agressividade para o discador **callcenter-issabel5**
(Issabel 5 / Rocky 8 / Asterisk 16), aplicadas sobre o upstream fixado no commit
`7b1b772` (v5.5.40).

## Instalação

```bash
# Verificar o que seria feito (não altera nada)
curl -fsSL https://raw.githubusercontent.com/Gabrielvix/callsell-discador/main/install.sh | bash -s -- --check

# Aplicar (sem reiniciar serviços)
curl -fsSL https://raw.githubusercontent.com/Gabrielvix/callsell-discador/main/install.sh | bash

# Aplicar e reiniciar (desloga agentes: use fora do expediente)
curl -fsSL https://raw.githubusercontent.com/Gabrielvix/callsell-discador/main/install.sh | bash -s -- --reiniciar
```

Em servidor zerado (Issabel 5 instalado, sem call center), o script instala o
`callcenter-issabel5` no commit fixado e aplica as correções. Em servidor já
instalado, aplica apenas os patches pendentes (registrados em
`/opt/issabel/dialer/.callsell-patches`).

Cada execução gera um backup em `/var/backups/callsell-discador/<data>/`.
Rollback: `bash install.sh --rollback /var/backups/callsell-discador/<data>`.

## O que é aplicado

| Item | Efeito |
|---|---|
| `0001` orçamento de discagem | Chamadas pendentes passam a ser descontadas em unidade de chamadas (alvo = agentes livres × fator), não de agentes. Elimina o "serrote" que zerava a discagem e o paliativo de trocar a fila. |
| `0001` `dialer.forzar_sobrecolocar` | O campo "Force more calls per agent" passa a valer: máximo de chamadas por agente livre (0/1 = teto antigo de 5). |
| `0002` limpezas a cada 30s | UPDATEs de chamadas órfãs deixam de rodar a cada ciclo de 3s. |
| `0003` ressincronização da fila | `QueueStatus` leve a cada 30s corrige agentes "presos" como ocupados no espelho de filas. Divergências viram `WARN` no log. |
| `0004` logs | Linhas `DEBUG`/`TIMING` só com `dialer.debug` ligado (~90 MB/dia a menos). |
| `0005` próximos números | Seleção dos números a discar sem `UNION`/filesort da tabela inteira (237 ms → ~1 ms por ciclo); checagem de campanha esgotada por existência (`LIMIT 1`) em vez de `COUNT(*)`. |
| `0006` modo preditivo | Previsão de agentes que vão liberar a partir das durações reais da campanha (últimas 500 em 7 dias): para cada agente em conversa há `t` s, P(terminar no tempo médio de atendimento \| já durou `t`). O ganho é o maior `k` com P(≥ `k` agentes livres) ≥ `dialer.qos`. Substitui o modelo exponencial, que contava vendas longas como "liberando". |
| `0007` tetos de segurança | Impede avalanche na troca de campanha: `max_canales=0` passa a usar `dialer.max_canales_default` (80); teto global `dialer.max_canales_globales` (100); CPS por ciclo `dialer.max_originate_ciclo` (20); orçamento desconta chamadas **ativas** (não só `esperando_contestar`); fator de arranque `dialer.factor_arranque` (3) até `dialer.min_muestras_asr` (50). WARN `SAFETY-CAP` no log. |
| `sql/001` índices | Índices em `calls` para limpezas, monitoramento, ASR, agendadas e seleção de próximos números. |
| `sql/002` config | Padrões `dialer.overcommit=1`, `dialer.forzar_sobrecolocar=12` e `dialer.predictivo=1` (não sobrescreve valores existentes). |
| `sql/003` tetos | Padrões dos tetos de segurança do 0007 (não sobrescreve valores existentes). |
| `conf/mariadb` | Buffer pool de 1G, 300 conexões, slow log em `/var/log/mariadb/slow.log`. Requer reinício do MariaDB. |
| retenção da CEL | `/usr/local/sbin/callsell-cel-retencao`, diário às 03:30: apaga em lotes (pela chave primária) eventos de `asteriskcdrdb.cel` mais antigos que `DIAS` de `/etc/callsell/cel-retencao.conf` (padrão 30; `0` desativa). A CDR não é tocada. |

## Ajuste de agressividade

Em **Call Center > Configuração**, "Force more calls per agent" define o máximo
de chamadas simultâneas por agente livre. O fator efetivo é `min(N, 1/ASR)`,
com o ASR dos últimos 30 min da campanha. Exige "overcommit" ligado. A mudança
vale em até 15s, sem reiniciar. `max_canales` da campanha continua sendo o teto
por campanha; se estiver **0**, vale `dialer.max_canales_default` (80). Acima
disso há o teto global `dialer.max_canales_globales` (100) e o CPS
`dialer.max_originate_ciclo` (20 originates/ciclo ≈ 3s).

Com **"Enable predictive dialer"** ligado, os agentes que devem liberar em breve
somam-se aos livres (e também são multiplicados pelo fator). "Service
percentage" (`dialer.qos`) é a confiança exigida: 0,9 é conservador, valores
menores discam mais e arriscam mais abandono na fila. Campanha nova / troca:
até `dialer.min_muestras_asr` amostras o fator fica limitado a
`dialer.factor_arranque` (padrão 3).

## Continuação / operação

Handoff e checklist do próximo dia útil: [`docs/AMANHA.md`](docs/AMANHA.md).

## Regenerar os patches

```bash
git clone https://github.com/ISSABELPBX/callcenter-issabel5.git /tmp/cc && cd /tmp/cc
git checkout 7b1b772 && git am --directory=setup/dialer_process/dialer /caminho/callsell-discador/patches/dialer/*.patch
# editar, commitar e exportar:
git format-patch --relative=setup/dialer_process/dialer -o /caminho/callsell-discador/patches/dialer 7b1b772..HEAD
```
