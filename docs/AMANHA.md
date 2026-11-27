# Handoff — operação de 27/11/2026

Documento de continuidade. Leia isto ao reabrir a sessão com a equipe logada.

## Estado em produção (26/11 ~19:30)

| Item | Valor |
|---|---|
| Pacote | CallSell Discador **1.2.0** (tetos de segurança 0007) |
| Repo | `https://github.com/Gabrielvix/callsell-discador` |
| Código | `/opt/issabel/dialer` com patches **0001–0006** |
| Backup da 1.1.0 | `/var/backups/callsell-discador/20261126-182936` |
| `dialer.forzar_sobrecolocar` | **12** |
| `dialer.predictivo` | **1** |
| `dialer.qos` | **0.9** |
| `dialer.overcommit` | **1** |
| Retenção CEL | 30 dias, cron 03:30 (`/etc/callsell/cel-retencao.conf`) |
| Log Asterisk `full` | só `error,notice,warning` (verbose/debug off no IssabelPBX) |

Rollback completo (desloga agentes):

```bash
bash /home/callsell-discador/install.sh --rollback /var/backups/callsell-discador/20261126-182936 --reiniciar
```

Ajuste fino sem reiniciar (vale em segundos / ≤15s):

- Baixar agressividade: Call Center → Configuração → "Force more calls per agent" (ex.: 10).
- Desligar preditivo: desmarcar "Enable predictive dialer".

## O que já foi resolvido

1. **Agressividade** — orçamento de discagem descontava pendentes em unidade errada (zerava a discagem). Corrigido no 0001. Fator efetivo = `min(forzar_sobrecolocar, 1/ASR)`.
2. **CPU do MariaDB** — índices em `calls`, limpezas a cada 30s (0002), seleção de números sem UNION/filesort (0005), tuning `99-callsell.cnf`.
3. **Preditivo** — modelo exponencial substituído por sobrevivência empírica (0006).
4. **CEL** — ~220 MB/dia; retenção em lotes pela PK, 30 dias.
5. **Log Asterisk `full`** — ~1 GB/dia de `Executing`; reduzido para notice/warning/error (não afeta CDR/CEL/queue_log/relatórios).

## Simulação offline (26/11) — referência

Campanha 2, ASR ~7,9%, 10 agentes, 1h simulada:

| Teto | Preditivo | Originadas/h | Conectadas/h | Abandono | Ocupação |
|---|---|---|---|---|---|
| 8 | sim | ~6.900 | ~560 | ~0% | ~53% |
| **12** | sim | ~9.500 | ~740 | ~0,7% | ~63% |
| 16 | sim | ~11.300 | ~840 | ~1,3% | ~58% |

Ponto de equilíbrio teórico ≈ `1/ASR` ≈ 12,7. Teto 12 foi o escolhido.

**Limite não coberto pela simulação:** capacidade do tronco (canais simultâneos e CPS da operadora). Com teto 12 e 10 agentes, pico simulado ~110 canais.

## Plano dos primeiros 30–60 min de operação

Coletar e decidir com dados reais (não “achismo”):

1. **Abandono na fila 7000** — meta informal &lt; 3–5%. Se passar, baixar fator para 10.
2. **Originadas / conectadas por hora** — comparar com 26/11 (antes do fator 12 + preditivo).
3. **CPU por processo** — MariaDB vs Asterisk vs `issabeldialer` vs PHP da interface.
4. **Slow log** — `/var/log/mariadb/slow.log` (consultas do discador e do monitoramento).
5. **Ciclos do discador** — linhas `TWO-BUDGET` em `/opt/issabel/dialer/dialerd.log` (ativar `dialer.debug` só se necessário; gera volume).
6. **Tronco** — rejeições / `chan_unavailable` / congestão; `core show channels count` em pico.

Comandos úteis:

```bash
# Canais e fila
asterisk -rx "core show channels count"
asterisk -rx "queue show 7000"

# Config do discador
mysql call_center -e "SELECT config_key,config_value FROM valor_config WHERE config_key LIKE 'dialer.%'"

# Carga
top -bn1 -o %CPU | head -20
systemctl status issabeldialer mariadb --no-pager

# Slow queries recentes
tail -100 /var/log/mariadb/slow.log

# Log do discador (últimos minutos)
tail -200 /opt/issabel/dialer/dialerd.log
```

## Incidente 27/11 ~10:42 (troca campanha 2 → 7)

`max_canales=0` + orçamento só descontando `esperando_contestar` → ~1100 Locals,
load ~40, agentes ociosos. Corrigido no **0007** — ver `docs/TETOS-SEGURANCA.md`
(inclui guia de ajuste com **várias campanhas simultâneas**).
Olhar `SAFETY-CAP` no `dialerd.log` se voltar a pressionar.

## O que ainda investigar (não feito de propósito)

- Pico antigo de **128 conexões** MySQL (com servidor ocioso ficou em 5; reavaliar sob carga).
- Polling de **campaign_monitoring** e **agent_console**.
- Origem eventual de muitos `asterisk -rx` (no dia 26 não era volume relevante).
- Rotação dupla do log `full` (Asterisk `rotatestrategy=rotate` + logrotate).
- Gargalo do `trunkbalance.php` / dialplan sob CPS alto.

## Arquivos-chave do pacote

| Caminho | Função |
|---|---|
| `install.sh` | Instala/atualiza/rollback (`--check`, `--reiniciar`) |
| `patches/dialer/0001–0007` | Correções do discador (0007 = tetos de segurança) |
| `sql/001-indices-calls.sql` | Índices (incl. `idx_cs_campaign_next`) |
| `sql/002-config-discador.sql` | Defaults overcommit / fator / preditivo |
| `sql/003-config-tetos-seguranca.sql` | Defaults dos tetos (global/CPS/arranque) |
| `docs/TETOS-SEGURANCA.md` | Tetos + ajuste multi-campanha |
| `conf/mariadb/99-callsell.cnf` | Tuning MariaDB |
| `bin/callsell-cel-retencao` | Purge CEL |
| `docs/` | Este handoff e notas |

## Decisões já tomadas com o cliente/operador

- Não discar clientes reais fora do horário / sem agentes (risco Anatel + queima de lista).
- Teste de carga em loopback: **adiado**; acompanhar com operação real.
- GitHub: `Gabrielvix/callsell-discador` (deploy key SSH no servidor).
