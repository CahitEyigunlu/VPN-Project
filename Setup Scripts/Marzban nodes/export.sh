export MAIN_SECRET='Fj2broLuwIA0Qna'
export LOKI_URL='http://178.20.231.209:3100'
chmod +x *.sh
./check-per-user-ip-deps.sh
./run_all.sh
./31_ulogd_service_fix.sh
./32_ulogd_service_fix.sh
./33.sh
./34_ulogd_logemu_fix.sh
./35_ulogd_service_fix.sh
./ulog_fix_once.sh
./90_health_check.sh