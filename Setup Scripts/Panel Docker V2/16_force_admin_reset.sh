#!/usr/bin/env bash
set -Eeuo pipefail
EMAIL="${1:-admin@yr5.net}"
PASS="${2:-rSYxgFbn61rncTv}"

XBD_ROOT="/opt/xboard"
APP_DIR="${XBD_ROOT}/Xboard"
COMPOSE_MY="${APP_DIR}/docker-compose.mysql.yml"
ENV_HOST="${APP_DIR}/.env"

log(){ echo -e "[INFO] $*"; }
die(){ echo -e "[ERROR] $*" >&2; exit 1; }
trap 'die "Hata, satır: $LINENO"' ERR

[[ -f "$COMPOSE_MY" ]] || die "$COMPOSE_MY yok"
[[ -f "$ENV_HOST"   ]] || die "$ENV_HOST yok. Önce 12_xboard_mysql_compose.sh"

cd "$APP_DIR"

log "Admin sıfırlanıyor: ${EMAIL}"
# PHP hata verirse konteyner komutu non-zero döner ve set -e nedeniyle betik durur.
docker compose --env-file "$ENV_HOST" -f "$COMPOSE_MY" run --rm -T -w /www \
  -e NEW_ADMIN_EMAIL="$EMAIL" -e NEW_ADMIN_PASS="$PASS" \
  web sh -lc 'cat > /tmp/force_admin.php; php /tmp/force_admin.php; rc=$?; rm -f /tmp/force_admin.php; exit $rc' <<'PHP'
<?php
require 'vendor/autoload.php';
$app = require_once 'bootstrap/app.php';
$kernel = $app->make(Illuminate\Contracts\Console\Kernel::class);
$kernel->bootstrap();

use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Facades\Hash;
use Illuminate\Support\Str;

$email = getenv('NEW_ADMIN_EMAIL') ?: 'admin@yr5.net';
$pass  = getenv('NEW_ADMIN_PASS')  ?: 'changeme';
$db    = env('DB_DATABASE');

/** Kullanıcı benzeri tabloyu bul **/
$tables = [];
foreach (DB::select('SHOW TABLES') as $r) foreach ((array)$r as $v) $tables[] = $v;

$candidates = [];
foreach ($tables as $t) {
  $cols = Schema::getColumnListing($t);
  if (!$cols) continue;
  $hasEmail = in_array('email',$cols,true) || in_array('username',$cols,true) || in_array('account',$cols,true);
  $hasPass  = in_array('password',$cols,true) || in_array('passwd',$cols,true) || in_array('pass',$cols,true);
  if ($hasEmail && $hasPass) $candidates[$t] = $cols;
}
if (!$candidates) { fwrite(STDERR,"No users-like table found.\n"); exit(2); }

$preferred = ['v2_user','v2_users','users','user'];
$table = null; $cols = [];
foreach ($preferred as $p) if (isset($candidates[$p])) { $table=$p; $cols=$candidates[$p]; break; }
if (!$table) { $table = array_key_first($candidates); $cols=$candidates[$table]; }

$has = fn($c) => in_array($c,$cols,true);
$emailCol = $has('email') ? 'email' : ($has('username') ? 'username' : ($has('account') ? 'account' : null));
$passCol  = $has('password') ? 'password' : ($has('passwd') ? 'passwd' : ($has('pass') ? 'pass' : null));
if (!$emailCol || !$passCol) { fwrite(STDERR,"No proper email/password columns on $table\n"); exit(2); }

/** Kolon nullability & defaultlerini oku (information_schema) */
$meta = DB::select(
  'SELECT COLUMN_NAME, IS_NULLABLE, COLUMN_DEFAULT, DATA_TYPE 
     FROM INFORMATION_SCHEMA.COLUMNS 
    WHERE TABLE_SCHEMA = ? AND TABLE_NAME = ?', [$db, $table]);
$need = [];
foreach ($meta as $m) {
  $name = $m->COLUMN_NAME;
  $isNN = ($m->IS_NULLABLE === 'NO');
  $hasDefault = ($m->COLUMN_DEFAULT !== null);
  // Skip PK/id, timestamps auto-handled aşağıda
  if (in_array($name, ['id'], true)) continue;
  if ($isNN && !$hasDefault) $need[$name] = strtolower($m->DATA_TYPE);
}

/** Baz set (email+password) */
$data = [$emailCol => $email, $passCol => Hash::make($pass)];

/** Admin bayrakları */
foreach (['is_admin','admin','is_staff','is_root','is_active','enabled','is_enable','status'] as $flag)
  if ($has($flag)) $data[$flag]=1;
if ($has('role')) $data['role']='admin';
if ($has('banned')) $data['banned']=0;
if ($has('email_verified_at')) $data['email_verified_at']=now();

/** Sık rastlanan alanlar */
if ($has('uuid'))  $data['uuid']  = (string) Str::uuid();
if ($has('token')) $data['token'] = Str::random(32);
if ($has('invite_code')) $data['invite_code'] = strtoupper(Str::random(10));
foreach (['balance','commission_balance','transfer_enable','u','d'] as $n)
  if ($has($n)) $data[$n]=0;
if ($has('expired_at')) $data['expired_at'] = null;

/** Kalan zorunlu alanları tipine göre doldur */
$fillIfNeeded = function($name, $type) use (&$data) {
  if (isset($data[$name])) return;
  switch ($type) {
    case 'int': case 'bigint': case 'tinyint': case 'smallint': case 'mediumint':
    case 'decimal': case 'double': case 'float':
      $data[$name] = 0; break;
    case 'datetime': case 'timestamp': case 'date':
      $data[$name] = now(); break;
    case 'json': $data[$name] = json_encode(new stdClass()); break;
    default:
      $data[$name] = ''; // varchar/text vs.
  }
};
foreach ($need as $colName => $type) $fillIfNeeded($colName, $type);

/** created_at/updated_at */
if (in_array('created_at',$cols,true) && !isset($data['created_at'])) $data['created_at']=now();
if (in_array('updated_at',$cols,true) && !isset($data['updated_at'])) $data['updated_at']=now();

/** Upsert */
$exists = DB::table($table)->where($emailCol,$email)->first();
if ($exists) {
  DB::table($table)->where($emailCol,$email)->update($data);
  echo "UPDATED:$table:$emailCol\n";
} else {
  DB::table($table)->insert($data);
  echo "CREATED:$table:$emailCol\n";
}

/** Admin path bilgisi */
$adminPath = null;
if (Schema::hasTable('configs')) {
  $row = DB::table('configs')->where('key','admin_path')->value('value');
  if ($row) $adminPath = $row;
}
if (!$adminPath && Schema::hasTable('v2_settings')) {
  $row = DB::table('v2_settings')->where('name','admin_path')->value('value');
  if ($row) $adminPath = $row;
}
echo "ADMIN_PATH:".($adminPath?:'admin')."\n";
PHP

# Redis throttle/cache temizliği
log "Redis throttle/cache temizleniyor (FLUSHALL)..."
docker exec -i xboard-redis redis-cli FLUSHALL >/dev/null 2>&1 || true

echo "[OK] Admin sıfırlandı: $EMAIL / $PASS"
