# CallSell Discador

Pacote único para replicar no Issabel 5 (Rocky 8 / Asterisk 16):

- **Discador** — patches de agressividade, preditivo, tetos de segurança, ASR=0
- **campaign_out** — campanha de saída, upload planilha/CSV, tabulação, schema
- **agent_console** — console do agente **sem popup de classificação** e sem webphone embutido
- **reciclar** — app `/reciclar` por status/tabulação

Upstream do discador fixado em `callcenter-issabel5` commit `7b1b772` (v5.5.40).

## Instalação recomendada (servidor novo / espelho)

```bash
cd /usr/src
git clone git@github.com:Gabrielvix/callsell-discador.git
cd callsell-discador

# Tudo: discador + módulos + cron do guard
./install.sh --all --with-cron --reiniciar
```

Via curl (baixa o repo e aplica):

```bash
curl -fsSL https://raw.githubusercontent.com/Gabrielvix/callsell-discador/main/install.sh \
  | bash -s -- --all --with-cron
```

## Opções do `install.sh`

| Opção | Efeito |
|--------|--------|
| `--check` | Só mostra o que faria |
| `--all` / `--com-modulos` | Inclui campaign_out + agent_console + reciclar |
| `--so-modulos` | Só módulos WWW (sem patches do discador) |
| `--with-cron` | Cron do `campaign_agent_guard` (4×/min) |
| `--with-amd` | Dialplan genérico `[campaign-amd]` |
| `--reiniciar` | Reinicia `issabeldialer` (desloga agentes) |
| `--sem-mariadb-cnf` | Não instala tuning MariaDB |
| `--rollback DIR` | Restaura backup do discador |

Só módulos (sem mexer no dialer):

```bash
./install.sh --so-modulos --with-cron
# ou:
bash scripts/install-modules.sh --with-cron
```

## O que os módulos trazem

| Pasta | Conteúdo |
|--------|-----------|
| `modules/campaign_out/` | Upload Spreadsheet/CSV, `paloSantoUploadGuard`, disposition, schema SQL |
| `modules/agent_console/` | Console sem webphone; popup de classificação **desligado** (`ENABLE_CALL_DISPOSITION=false`) |
| `modules/reciclar/` | App em `/reciclar` (ícone na lista de campanhas) |
| `modules/dialer-files/` | Snapshot do discador desta referência (diagnóstico / fallback) |
| `patches/dialer/` | Série `0001`…`0008` aplicada sobre o upstream |
| `sql/` | Índices + defaults de `valor_config` (overcommit, tetos) |

Arquivos críticos validados na instalação dos módulos:

- `campaign_out/libs/paloSantoUploadGuard.class.php` (preview/upload)
- `campaign_out/libs/paloSantoCallDisposition.class.php` (tabulação)
- `agent_console` com actions `getdispositions` / `savedisposition`
- `/reciclar/index.php`

## Ajuste de agressividade

Em **Call Center > Configuração**:

- **Force more calls per agent** → `dialer.forzar_sobrecolocar` (padrão do pacote: **17**)
- **Overcommit** ligado
- **Predictive** ligado

Tetos (`valor_config`):

- `dialer.max_canales_globales` (padrão: **100** — subir depois de upgrade de CPU)
- `dialer.max_canales_default` (padrão: **80** quando a campanha tem `max_canales=0`)
- `dialer.max_originate_ciclo` (padrão: **30** originates por ciclo de ~3s)
- `dialer.factor_arranque` **10** / `dialer.min_muestras_asr` **30** (arranque frio)

Patch `0008`: com ASR ~0% o fator **não** cai mais para 1:1; usa arranque / forzar.

## Segurança / não quebrar produção

- Backup em `/var/backups/callsell-discador*`
- Schema MySQL só **ADD** colunas/tabelas se faltarem
- Cron só se ainda não existir
- AMD só com `--with-amd` e não sobrescreve `[campaign-amd]` custom
- `dialerd.conf` local **não** é sobrescrito pelos patches
- Uploads existentes de `campaign_out/tmp/uploads` são preservados
- `INSERT IGNORE` em `valor_config` não sobrescreve valor que o operador já gravou
- Rota de saída: corrige o destino de congestionamento que o Issabel gravava vazio
- `trunkbalance` só é desativado quando o módulo está ligado **e** a tabela não tem regra

## O que uma instalação `--all` aplica

1. Patches `0001`–`0008` do discador (o `0008` não volta a 1 chamada por agente quando o ASR é zero)
2. Índices e defaults: overcommit ligado, 17 chamadas por agente, teto global 100, 30 originates por ciclo
3. `campaign_out` com `paloSantoUploadGuard` e schema de tabulação
4. `agent_console` com a classificação ao fim da chamada desligada
5. App `/reciclar`
6. Correção do destino de congestionamento em Rotas de Saída
7. Desativação do `trunkbalance` vazio (ele dispara um PHP em toda chamada)

## Softphone (WebRTC)

Este pacote instala o agent console **com tabulação e sem webphone**.  
Se o cliente precisar de softphone embutido, use o módulo separado  
[`callsell-discador-modulos/webphone_webrtc`](https://github.com/Gabrielvix/callsell-discador-modulos) **depois**, ciente de que substitui o `agent_console`.

## Continuação / operação

Handoff: [`docs/AMANHA.md`](docs/AMANHA.md).
