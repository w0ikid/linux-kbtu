# SIS5: что сделано и как это работает

Шпаргалка к защите. Репозиторий: https://github.com/w0ikid/linux-kbtu/tree/main/sis5

## 0. Исходная ситуация

- Единственная настоящая VM: Oracle Cloud `VM.Standard.A1.Flex`, регион eu-frankfurt-1.
  - 2 OCPU arm64 (Ampere Neoverse-N1), 12 GB RAM, диск 49 GB.
  - Ubuntu 22.04.5, публичный IP 130.61.33.223.
- На хосте нет `/dev/kvm`: Oracle не даёт вложенную виртуализацию на A1. Запустить полноценную KVM-VM нельзя.
- Поэтому «VM» — системные контейнеры LXD, как `sis4-test` в SIS4. Каждый такой контейнер:
  - грузит свой systemd из облачного образа Ubuntu;
  - имеет свой eth0 и IP, свой SSH, свой cloud-init;
  - имеет лимиты CPU, RAM и диска.

  Ядро общее с хостом. На хосте с KVM достаточно указать `type = "virtual-machine"`, остальной конфиг тот же.
- Инструменты на Oracle:
  - OpenTofu 1.13.10 (поставили бинарник в `/usr/local/bin/tofu`);
  - провайдер `terraform-lxd/lxd` 3.1.x;
  - LXD 5.0.11;
  - Docker 29.8 и buildx.

## 1. Задание 1: свой образ, Docker Hub, запуск на VM

**Приложение** `app/main.go` — HTTP-сервис на Go, порт 8080:
- `GET /` отдаёт JSON: версию, hostname контейнера, имя VM (`NODE_NAME`), uptime и счётчик запросов;
- `GET /healthz` отдаёт `ok` для проверок.

**Dockerfile** — multi-stage:
1. `golang:1.23-alpine` компилирует статический бинарник (`CGO_ENABLED=0`).
2. `gcr.io/distroless/static-debian12:nonroot` получает только этот бинарник. В образе нет shell и пакетного менеджера, процесс работает не от root. Итоговый образ 2.83 MB.

`--platform=$BUILDPLATFORM` и `GOARCH=$TARGETARCH`: компилятор работает на архитектуре сборщика и собирает под целевую. Так получаем образы arm64 и amd64 без QEMU.

**Команды** (выполнялись на Oracle):
```bash
docker build --build-arg VERSION=1.0 -t sis5-hello:1.0 .        # локальная проверка
docker login -u w0ikid --password-stdin                          # Access Token, Read & Write
docker buildx create --name sis5-builder --driver docker-container
docker buildx build --builder sis5-builder --platform linux/amd64,linux/arm64 \
  --build-arg VERSION=1.0 -t w0ikid/sis5-hello:1.0 -t w0ikid/sis5-hello:latest --push .
docker buildx imagetools inspect w0ikid/sis5-hello:1.0          # видно amd64 + arm64
```
Проблема: первый токен был только на чтение, push вернул `401 ... insufficient scopes`. Решение: новый токен с правами Read & Write.

Зачем отдельный builder `docker-container`: стандартный драйвер `docker` не пушит multi-platform образ.

**Как образ попадает на VM.** cloud-init на app VM ставит `docker.io` и создаёт systemd-юнит `sis5-hello.service`:
- `ExecStartPre=docker pull w0ikid/sis5-hello:1.0` тянет образ именно из Docker Hub;
- `ExecStart=docker run -p 8080:8080 -e NODE_NAME=%H ...`, где `%H` — имя VM;
- `Restart=always`.

## 2. Задание 2: описание всех VM

| Машина | Кто создаёт | Ресурсы | Сеть | Образ |
|---|---|---|---|---|
| oracle (хост) | консоль OCI | 2 OCPU, 12 GB, 49 GB | enp0s6 10.0.0.209, публичный 130.61.33.223 | Ubuntu 22.04.5 |
| sis4-test | shell-скрипт SIS4 | без лимитов | lxdbr0, 10.182.196.10 | ubuntu:22.04 arm64 |
| sis5-app-1 | OpenTofu | 1 CPU, 768 MiB, 6 GiB | sis5br0, 10.55.5.11 | ubuntu:22.04 arm64 |
| sis5-app-2 | OpenTofu | 1 CPU, 768 MiB, 6 GiB | sis5br0, 10.55.5.12 | ubuntu:22.04 arm64 |
| sis5-proxy | OpenTofu | 1 CPU, 512 MiB, 3 GiB + том 1 GiB | sis5br0, 10.55.5.10; хост 127.0.0.1:8095 → :80 | ubuntu:22.04 arm64 |

**Сети:**
- `enp0s6` — выход хоста в VCN Oracle.
- `docker0` 172.17.0.0/16 — Docker на хосте.
- `lxdbr0` 10.182.196.0/24 — сеть SIS4.
- `sis5br0` 10.55.5.0/24 — новая сеть: NAT, DHCP .100–.200, IPv6 выключен, домен `sis5.lan`. VM берут фиксированные адреса .10–.12 вне диапазона DHCP.

**Устройства LXD:**
- `eth0` (nic): мост sis5br0 и фиксированный `ipv4.address`.
- `root` (disk): пул `default` (btrfs, loop-файл 25 GiB), квота размера на каждую VM.
- `logs` (disk, только proxy): отдельный том `sis5-proxy-logs`, смонтирован в `/var/log/nginx`. Логи переживают пересоздание VM.
- `http` (proxy device): хост `127.0.0.1:8095` → VM `:80`. Слушает только loopback, из интернета порт недоступен.

**Профиль `sis5-base`:**
- `security.nesting=true` и перехват `mknod`/`setxattr`: без них Docker внутри контейнера не работает;
- `boot.autostart=true`: VM поднимаются после перезагрузки хоста.

`sis4-test` не трогали: на него смотрит inventory Ansible из SIS4. У SIS5 своя сеть, setup-ы не мешают друг другу.

## 3. Задание 3: конфиг OpenTofu (`tofu/`)

| Файл | Что внутри |
|---|---|
| `versions.tf` | версии tofu и провайдеров; LXD через unix-сокет (`ubuntu` в группе `lxd`, sudo не нужен) + remote `ubuntu` (simplestreams) для образов |
| `variables.tf` | `prefix`, `app_image`, `app_count`, `network_cidr`, `storage_pool`, лимиты app/proxy, порт |
| `main.tf` | все ресурсы, см. ниже |
| `outputs.tf` | IP, URL, команда ssh |
| `templates/` | cloud-init для app и proxy, шаблон Ansible inventory |

**Ресурсы (11 штук):**
1. `tls_private_key.ssh` + `local_sensitive_file`: ключ ED25519 для SSH на все VM. Файл `tofu/sis5_ed25519`, права 0600, в git не попадает.
2. `lxd_image.ubuntu`: копия `ubuntu:22.04` в локальном хранилище образов.
3. `lxd_network.bridge`: мост `sis5br0`.
4. `terraform_data.host_firewall`: правила iptables через `local-exec`. Docker ставит FORWARD в DROP, образ Oracle режет чужой INPUT. Без этих правил VM не получат DHCP и интернет. При `destroy` правила удаляются.
5. `lxd_profile.base`: общий профиль.
6. `lxd_storage_volume.proxy_logs`: том для логов.
7–8. `lxd_instance.app` (`for_each` по `local.apps`): app-1 и app-2.
9. `lxd_instance.proxy`: nginx, round-robin по всем app (upstream строится в шаблоне циклом `%{ for }`).
10. `local_file.inventory`: inventory для Ansible, мост к SIS4.

**Что стоит объяснить на защите:**
- `cidrhost(var.network_cidr, 10 + i)` считает IP из подсети. Сменили `app_count` или подсеть — адреса пересчитались сами.
- `for_each` вместо `count`: VM адресуются по имени, удаление одной не сдвигает остальные.
- `execs` с `trigger = "once"` и `fail_on_error = true`: `apply` ждёт конец cloud-init и ответ `/healthz`. Сломанная VM валит apply, а не проходит «успешно».
- `depends_on = [lxd_instance.app]` у proxy: nginx стартует, когда backend-ы уже есть.
- `.gitignore`: state, ключ, inventory и `.terraform/` в репозиторий не попадают. `.terraform.lock.hcl` коммитится: он фиксирует версии провайдеров.

**Что пошло не так при первом запуске:**
1. Proxy с лимитом 256 MiB завис на `apt install nginx`: `lxc info` показал 255.77 MiB из 256. Подняли лимит до 512 MiB. Tofu пометил proxy как *tainted*, и следующий apply его пересоздал: `2 added, 0 changed, 1 destroyed`.
2. `ipv4_address` у app VM показывал адрес docker0 (172.17.0.1). Исправили: `wait_for { nic = "eth0" }`, а в outputs берём заданные адреса.

## 4. Задание 4: с нуля

```bash
cd ~/linuxForDevopsAndCloud/sis5/tofu     # на Oracle
tofu destroy -auto-approve                # Destroy complete! Resources: 11 destroyed.
lxc list sis5                             # пусто; сети, профиля, тома и iptables-правил нет
time tofu apply -auto-approve             # Apply complete! Resources: 11 added  (5m03s)
../scripts/verify.sh                      # 8/8 OK + round-robin app-1/app-2
tofu plan -detailed-exitcode              # 0 = изменений нет (идемпотентность)
tofu plan -var prefix=sis5b               # переименование: 7 add, 2 change, 7 destroy
```
Логи всех шагов лежат в `logs/` (01–07).

## 5. Как показать вживую на защите

```bash
ssh oracle
cd ~/linuxForDevopsAndCloud/sis5/tofu
tofu state list                           # 11 ресурсов
tofu output
lxc list sis5
curl -s http://127.0.0.1:8095/ ; curl -s http://127.0.0.1:8095/   # node меняется
ssh -i sis5_ed25519 ubuntu@10.55.5.11 'sudo docker ps'
../scripts/verify.sh
# полный цикл (~5 минут):
tofu destroy -auto-approve && tofu apply -auto-approve
```

## 6. Возможные вопросы

- **Terraform и OpenTofu — в чём разница?** OpenTofu — open-source форк Terraform 1.5 (лицензия MPL) под Linux Foundation. Язык HCL, провайдеры и state совместимы.
- **Что такое state?** JSON `terraform.tfstate`: связь между ресурсами конфига и реальными объектами (id, атрибуты). По нему `plan` считает разницу. В git его не кладут: там чувствительные данные, у нас приватный SSH-ключ.
- **plan и apply?** `plan` показывает разницу между конфигом и реальностью. `apply` применяет её.
- **Что такое tainted?** Ресурс создан, но создание упало. При следующем apply tofu его пересоздаст.
- **Почему не KVM?** На Ampere A1 в Oracle нет `/dev/kvm`. LXD-контейнер даёт тот же уровень описания: CPU, RAM, диск, NIC, образ, cloud-init.
- **Как VM получает настройки?** Через `user.user-data` (cloud-init): SSH-ключ, пакеты, файлы, `runcmd`.
- **Почему distroless?** Маленький образ (2.83 MB), нет shell, меньше поверхность атаки, процесс не от root.
- **Зачем nesting?** Docker внутри контейнера создаёт свои namespaces и cgroups. Без `security.nesting` LXD это запрещает.
