-- Tetos de segurança do discador (patch 0007).
-- Evitam avalanche de originates quando max_canales da campanha é 0/NULL
-- ou quando se troca de campanha sem ASR estável.
-- INSERT IGNORE: não sobrescreve o que o operador já configurou.

USE call_center;

INSERT IGNORE INTO valor_config (config_key, config_value) VALUES
    ('dialer.max_canales_default', '80'),
    ('dialer.max_canales_globales', '100'),
    ('dialer.max_originate_ciclo', '20'),
    ('dialer.factor_arranque', '3'),
    ('dialer.min_muestras_asr', '50');
