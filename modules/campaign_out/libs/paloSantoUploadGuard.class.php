<?php
/**
 * Validação segura de uploads (planilha/CSV) para campaign_out.
 *
 * API usada pelos uploaders Spreadsheet e CSV:
 *   $guard = paloSantoUploadGuard::validateUploadedFile($_FILES['phonefile'], array(
 *       'allowed_extensions' => array('csv', 'txt', 'xlsx', 'xls'),
 *       'max_bytes' => 80 * 1024 * 1024,
 *   ));
 *   // $guard = array('ok' => bool, 'error' => string)
 */
class paloSantoUploadGuard
{
    /**
     * @param array $file    Entrada de $_FILES[...]
     * @param array $options allowed_extensions (string[]), max_bytes (int)
     * @return array{ok:bool,error:string}
     */
    public static function validateUploadedFile($file, $options = array())
    {
        $allowed = isset($options['allowed_extensions']) && is_array($options['allowed_extensions'])
            ? $options['allowed_extensions']
            : array('csv', 'txt');
        $maxBytes = isset($options['max_bytes']) ? (int)$options['max_bytes'] : (80 * 1024 * 1024);
        if ($maxBytes <= 0) {
            $maxBytes = 80 * 1024 * 1024;
        }

        if (!is_array($file)) {
            return self::_fail(_tr('Call file not specified or failed to be uploaded'));
        }

        if (!isset($file['error']) || (int)$file['error'] !== UPLOAD_ERR_OK) {
            return self::_fail(self::_uploadErrorMessage(isset($file['error']) ? (int)$file['error'] : -1));
        }

        if (empty($file['tmp_name']) || !is_uploaded_file($file['tmp_name'])) {
            return self::_fail(_tr('Call file not specified or failed to be uploaded'));
        }

        $size = isset($file['size']) ? (int)$file['size'] : 0;
        if ($size <= 0) {
            $size = @filesize($file['tmp_name']);
        }
        if ($size === false || $size <= 0) {
            return self::_fail(_tr('Call file not specified or failed to be uploaded'));
        }
        if ($size > $maxBytes) {
            return self::_fail(sprintf(
                _tr('File exceeds maximum allowed size (%s)'),
                self::_formatBytes($maxBytes)
            ));
        }

        $name = isset($file['name']) ? (string)$file['name'] : '';
        $ext = strtolower(pathinfo($name, PATHINFO_EXTENSION));
        $allowedLower = array();
        foreach ($allowed as $e) {
            $allowedLower[] = strtolower((string)$e);
        }
        if ($ext === '' || !in_array($ext, $allowedLower, true)) {
            return self::_fail(sprintf(
                _tr('Invalid file type. Allowed: %s'),
                implode(', ', $allowedLower)
            ));
        }

        // Bloqueia nomes com path traversal
        if ($name !== '' && (strpos($name, '..') !== false || strpos($name, '/') !== false || strpos($name, '\\') !== false)) {
            return self::_fail(_tr('Invalid file name'));
        }

        return array('ok' => true, 'error' => '');
    }

    private static function _fail($message)
    {
        return array(
            'ok'    => false,
            'error' => (string)$message,
        );
    }

    private static function _uploadErrorMessage($code)
    {
        switch ($code) {
            case UPLOAD_ERR_INI_SIZE:
            case UPLOAD_ERR_FORM_SIZE:
                return _tr('File exceeds maximum allowed size');
            case UPLOAD_ERR_PARTIAL:
                return _tr('File was only partially uploaded');
            case UPLOAD_ERR_NO_FILE:
                return _tr('Call file not specified or failed to be uploaded');
            case UPLOAD_ERR_NO_TMP_DIR:
                return _tr('Missing temporary folder for uploads');
            case UPLOAD_ERR_CANT_WRITE:
                return _tr('Failed to write uploaded file to disk');
            case UPLOAD_ERR_EXTENSION:
                return _tr('Upload blocked by server extension');
            default:
                return _tr('Call file not specified or failed to be uploaded');
        }
    }

    private static function _formatBytes($bytes)
    {
        $bytes = (int)$bytes;
        if ($bytes >= 1048576) {
            return round($bytes / 1048576, 1).' MB';
        }
        if ($bytes >= 1024) {
            return round($bytes / 1024, 1).' KB';
        }
        return $bytes.' B';
    }
}
