# Защита: команды для показа

Шпаргалка к финальной защите. Подробное описание проекта лежит в [final/README.md](final/README.md).

| Что | Адрес |
|---|---|
| **Сайт для пользователей** | **https://kbtu-linux.duckdns.org** |
| Тот же сайт по IP Oracle | https://vikunja.130.61.33.223.sslip.io |
| Запасной сервер (Linode): до failover там страница «Hot standby» | https://vikunja-standby.172.239.233.6.sslip.io |
| Мониторинг (Prometheus) | https://monitor.172.239.233.6.sslip.io |
| Консоль Oracle Cloud | https://cloud.oracle.com/compute/instances |
| Консоль Linode | https://cloud.linode.com/linodes |

Логин на сайте `demo`, в мониторинге `admin`. Пароли создаются при деплое и в git не попадают, их можно посмотреть на сервере (шаг 2).

---

## 0. Один раз: доступ с ноутбука

`~/.ssh/config` на ноутбуке:

```
Host oracle
    HostName 130.61.33.223
    User ubuntu
    IdentityFile ~/.ssh/oracle_130_61_33_223.key

# Cloud Firewall Linode пускает SSH только с IP Oracle, поэтому заходим через Oracle
Host akamai
    HostName 172.239.233.6
    User ubuntu
    ProxyJump oracle
    IdentityFile ~/.ssh/id_ed25519
```

---

## 1. Машины работают

Консоли Oracle и Linode в браузере (ссылки выше): оба сервера в статусе **Running**.

LXD-контейнер приложения на Oracle:

```bash
ssh oracle
lxc list
```

Что создал OpenTofu (оба стека):

```bash
cd ~/linux-kbtu
tofu -chdir=final/tofu state list
tofu -chdir=infra/linode state list
```

---

## 2. Приложение

Пароли для входа (на Oracle):

```bash
cat ~/linux-kbtu/final/ansible/credentials/demo_password; echo
cat ~/linux-kbtu/infra/linode/credentials/monitor_password; echo
```

Открыть https://kbtu-linux.duckdns.org и войти как `demo`. Запасной адрес показывает «Hot standby»: Vikunja там запускается только при failover, а база всё время получает данные с Oracle.

Что крутится внутри контейнера:

```bash
lxc exec sis6-app -- systemctl status vikunja --no-pager
lxc exec sis6-app -- docker ps
```

---

## 3. Smoke-тесты

```bash
cd ~/linux-kbtu
./final/smoke_test.sh
```

Около 2 минут. Внизу `PLAY RECAP` с `failed=0` на трёх машинах (`linode-ams`, `oracle-host`, `sis6-app`).

---

## 4. Одна кнопка (логи)

Холодный прогон: перед ним был `destroy.sh --all --purge`, то есть не было ни серверов, ни state, ни скачанных образов.

```bash
cd ~/linux-kbtu/final/logs/runs
head -40 deploy-20261223T202213Z.log     # начало: "до запуска" всё по нулям
tail -45 deploy-20261223T202213Z.log     # конец: таблица этапов, 702 s (11 min 42 s)
```

Тот же лог на GitHub: [final/logs/runs/deploy-20261223T202213Z.log](final/logs/runs/deploy-20261223T202213Z.log).

Запустить вживую (на уже поднятом проекте около 3 минут, ничего не меняется, `changed=0`):

```bash
cd ~/linux-kbtu
./final/deploy.sh
```

Полностью с нуля (11 минут, удаляет оба сервера, у Linode будет **новый IP**):

```bash
./final/destroy.sh --all --purge
./final/deploy.sh
```

---

## 5. Telegram-алерт (вау-момент)

Команды запускаются **в терминале на Oracle**, а не в чате с ботом.

```bash
ssh oracle
lxc exec sis6-app -- docker stop vikunja
```

Через 1–2 минуты бот присылает 🔴 «Vikunja не работает». Сайт в это время отдаёт 502.

```bash
lxc exec sis6-app -- docker start vikunja
```

Через минуту приходит ✅.

Активные алерты прямо сейчас:

```bash
ssh akamai 'curl -s localhost:9093/api/v2/alerts'
```

---

## 6. Репликация и failover (главный вау)

Создай проект на сайте (например «Защита») и сразу посмотри на реплику в Амстердаме, он уже там:

```bash
ssh akamai 'sudo docker exec standby-db psql -U vikunja -d vikunja -c "select id, title from projects"'
ssh akamai 'sudo docker exec standby-db psql -U vikunja -d postgres -c "select pg_is_in_recovery(), status, sender_host from pg_stat_wal_receiver"'
```

`t | streaming | 10.66.6.10`: это реплика, и она получает данные с Oracle.

Учебная авария. Останавливаем контейнер приложения целиком:

```bash
ssh oracle
lxc stop sis6-app
```

Сайт отдаёт 502, в Telegram приходит 🔴. Переключаемся на Амстердам:

```bash
cd ~/linux-kbtu
./final/failover.sh
```

Примерно через 15–30 секунд https://kbtu-linux.duckdns.org снова открывается, уже с Linode, и там есть проект «Защита». В Telegram приходит 🟠 «Failover». Проверить, куда смотрит домен:

```bash
getent hosts kbtu-linux.duckdns.org     # 172.239.233.6, то есть Linode
```

Возврат на Oracle (данные, записанные на Linode, переносятся обратно, около 4 минут):

```bash
./final/failback.sh
```

Только проверить, что failover сработает, ничего не меняя:

```bash
./final/failover.sh --check
```

---

## 7. Туннель и бэкапы

WireGuard между серверами (свежий `latest handshake`):

```bash
ssh oracle 'sudo wg show'
ping -c 3 10.77.0.2          # с Oracle: Linode через туннель
```

Сделать бэкап прямо сейчас и посмотреть, что копия ушла в Амстердам:

```bash
lxc exec sis6-app -- systemctl start vikunja-backup.service
lxc exec sis6-app -- journalctl -u vikunja-backup -n 5 --no-pager
```

Зашифрованные снапшоты на Linode:

```bash
ssh akamai 'sudo restic -r /srv/restic/sis6 -p /etc/restic-sis6.pass snapshots'
```

Расписание: бэкап в 03:00, в 04:00 проверка восстановления (бэкап разворачивается во временную базу и сверяется), проверка мониторинга каждые 2 минуты:

```bash
lxc exec sis6-app -- systemctl list-timers --no-pager | grep vikunja
ssh akamai 'systemctl list-timers --no-pager | grep sis6'
systemctl list-timers --no-pager | grep sis6
```

---

## 8. Безопасность

Файрвол Linode: наружу открыты только 22/80/443 и WireGuard, порт бэкапов доступен только из туннеля:

```bash
ssh akamai 'sudo ufw status'
```

Внутренние порты снаружи закрыты (проверка с Oracle):

```bash
for p in 22 443 8000 9090 9093 5432; do timeout 2 bash -c "</dev/tcp/172.239.233.6/$p" 2>/dev/null && echo "$p open" || echo "$p closed"; done
```

Ожидаемо: 22 и 443 open, остальные closed.

PostgreSQL открыт только для реплики, остальным DROP:

```bash
lxc exec sis6-app -- iptables -S DOCKER-USER
```

SSH без root и без паролей, пользователи и sudo:

```bash
lxc exec sis6-app -- cat /etc/ssh/sshd_config.d/10-hardening.conf
lxc exec sis6-app -- getent group sysadmin deploy audit automation backup
lxc exec sis6-app -- ls /etc/sudoers.d/
```

Секретов нет в git:

```bash
cd ~/linux-kbtu
git check-ignore -v final/ansible/credentials infra/linode/credentials final/tofu/terraform.tfstate
```
