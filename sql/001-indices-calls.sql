-- Índices para as consultas quentes do discador e do monitoramento de campanhas.
-- Idempotente (MariaDB >= 10.0). Executa online: ALGORITHM=INPLACE, LOCK=NONE.

USE call_center;

ALTER TABLE calls
    -- Limpeza de chamadas órfãs: WHERE status IN ('Placing','Ringing') AND datetime_originate < ?
    ADD INDEX IF NOT EXISTS idx_cs_status_originate (status, datetime_originate),
    -- Chamadas ativas por campanha, GROUP BY status do monitoramento, contagem de restantes
    ADD INDEX IF NOT EXISTS idx_cs_campaign_status (id_campaign, status, end_time),
    -- ASR dos últimos 30 min por campanha (fator de sobre-discagem)
    ADD INDEX IF NOT EXISTS idx_cs_campaign_fecha (id_campaign, fecha_llamada),
    -- Chamadas agendadas para agente: WHERE agent IS NOT NULL / agent = ?
    ADD INDEX IF NOT EXISTS idx_cs_agent (agent, id_campaign),
    -- Seleção dos próximos números a discar por campanha (sem filesort na tabela inteira)
    ADD INDEX IF NOT EXISTS idx_cs_campaign_next (id_campaign, date_init, retries, id),
    ALGORITHM=INPLACE, LOCK=NONE;

ANALYZE TABLE calls;
