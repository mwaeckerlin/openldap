# Architecture of the OpenLDAP image

| | |
| --- | --- |
| Audience | Operators and developers of `mwaeckerlin/openldap` |
| Basis | `Dockerfile`, `init.cpp`, `docker-compose.yml`, `example/`, the tests under `tests/` |
| Document | Build, start, backup, restore and deployment of the image, state of 2026-10-30 |

The diagrams are written in the `plantuml` blocks of this file; `npm run build:doc` renders them to the SVG files beside it. Every external dependency is named by its function; [12.1](#121-logical-designations) maps the functions to their suppliers.

## 1. Introduction and Goals

`mwaeckerlin/openldap` runs the [directory server](#directory-server) for one domain, without a shell or root, configured with environment variables. [Directory clients](#directory-clients) read and write accounts and groups. A start either restores a pending LDIF export or backs up the existing directory before serving it.

### 1.1 Requirements Overview

The operator sets `DOMAIN`, starts the container, and backs up, restores and upgrades through volumes. The features are numbered in [FEATURES.md](FEATURES.md).

![User story](openldap-user-story.svg)

<details>
<summary>PlantUML source</summary>

```plantuml
@startuml openldap-user-story
hide empty description
state "Old container" as old
state "Directory exported" as exported
state "Container started" as started
state "Start refused" as refused
state "Directory served" as served
state "Restore pending" as pending
state "Stopped" as stopped
[*] --> started : docker compose up
[*] --> old
old --> exported : slapcat to /var/backups, docker cp out
exported --> pending : new container, export in /var/restore
started --> refused : DOMAIN missing, invalid value, unreadable certificate
refused --> started : variable corrected, restart
started --> served : backup of the existing directory, slapd starts
served --> pending : file *data.ldif copied into /var/restore
pending --> served : restart restores the file
pending --> refused : file cannot be restored, directory kept
served --> stopped : docker stop, exit status 0
stopped --> started : docker start
@enduml
```

</details>

### 1.2 Quality Goals

1. **Security:** no shell, no package manager, no root, every variable validated before it reaches the configuration, anonymous clients may only log in by default.
2. **Data safety:** a backup of existing data on starts without a pending restore; a failed restore preserves the existing directory.
3. **Compatibility:** the image name, the variables, the ports, the volume paths and both certificate layouts of the image of 2022 stay, for its public users.

### 1.3 Stakeholders

| Role | Expectation |
| --- | --- |
| Operator | starts the server with variables only and upgrades from the old image with a way back |
| Administrator of the directory | manages entries with a [directory client](#directory-clients) |
| Developer of the image | builds and tests the image with the npm scripts of the family |

## 2. Architecture Constraints

- Build stages on `mwaeckerlin/very-base`, runtime on `mwaeckerlin/scratch`, which carries no shell; the start program is therefore a static binary compiled from `init.cpp`, as in `mwaeckerlin/redis`.
- No version is written into the `Dockerfile`: the packages of the [directory server](#directory-server) come from the [package repository](#package-repository) at build time.
- Configuration comes from environment variables with defaults; no file has to be mounted or edited.
- The volume paths `/ssl`, `/etc/ldap`, `/var/lib/ldap`, `/var/backups` and `/var/restore` of the old image stay.
- No multi-master replication: the variables `MULTI_MASTER_REPLICATION` and `SERVER_NAME` had no effect since 2018 and are ignored.

## 3. Context and Scope

### 3.1 Business Context

![Business context](openldap-context.svg)

<details>
<summary>PlantUML source</summary>

```plantuml
@startuml openldap-context
left to right direction
actor "Operator" as operator
rectangle "mwaeckerlin" {
  component "mwaeckerlin/openldap" as ldap
}
rectangle "Operator's systems" {
  component "[[#directory-clients Directory clients]]" as clients
  component "[[#certificate-authority Certificate authority]]" as ca
  database "volumes" as volumes
}
clients --> ldap : LDAP 389, StartTLS, LDAPS 636
ca --> volumes : certificate in /ssl
ldap --> volumes : database, configuration, backups, restore
operator --> ldap : environment variables
operator --> volumes : *data.ldif into /var/restore
@enduml
```

</details>

### 3.2 Technical Context

| Interface | Partner | Protocol |
| --- | --- | --- |
| port 389 | [directory clients](#directory-clients) | LDAP, StartTLS with a certificate |
| port 636 | [directory clients](#directory-clients), only with a certificate | LDAPS, TLS 1.2 or newer |
| `/ssl` | [certificate authority](#certificate-authority) | `live/<DOMAIN>/cert.pem`, `privkey.pem`, `chain.pem`, or `<DOMAIN>.pem`, `.key`, `-ca.crt` |
| `/var/restore`, `/var/backups` | operator | LDIF files |

## 4. Solution Strategy

- **One static start program.** `init.cpp` validates the environment, writes `/etc/ldap/slapd.conf` on every start, backs up or restores with `slapcat` and `slapadd`, starts `slapd` and passes `SIGTERM` and `SIGINT` to it.
- **Configuration file, not `cn=config`.** `slapd.conf` is generated anew from the variables on every start, so a changed variable takes effect with a restart.
- **Restore into a separate directory.** `slapadd` writes into `/var/lib/ldap/.restore`; only after it succeeds is `data.mdb` replaced.
- **Health check without a client tool.** `--healthcheck` sends an LDAP simple bind as the administrator to `127.0.0.1:389`, encoded by the program itself.

## 5. Building Block View

### 5.1 Build Stages

![Build stages](openldap-building-blocks.svg)

<details>
<summary>PlantUML source</summary>

```plantuml
@startuml openldap-building-blocks
rectangle "mwaeckerlin" {
  component "mwaeckerlin/very-base" as base
  component "mwaeckerlin/scratch" as scratch
  component "stage init" as init
  component "stage build" as build
  component "runtime image" as runtime
  artifact "init.cpp" as source
  artifact "samba, openssh-lpk, ldapns schemas" as schemas
}
rectangle "Package repository" as repository [[#package-repository]] {
  artifact "[[#directory-server directory server]] packages" as packages
}
base --> init
source --> init : g++ -static
base --> build
packages --> build : server, backend mdb, clients, memberof, refint
schemas --> build
init --> build : /usr/bin/init
build --> runtime : /root/ tree
scratch --> runtime
@enduml
```

</details>

| Building block | Content |
| --- | --- |
| stage `init` | compiles `init.cpp` statically and strips it |
| stage `build` | creates the user `ldap` (uid 102, group `shared-access`), installs the packages with the build arguments `backend` and `overlays`, adds the three schemas of this repository, collects `slapd`, `ldapmodify`, the modules and their libraries, and links `slapadd`, `slapcat`, `slapindex`, `slappasswd` and `slaptest` to `slapd` |
| runtime image | `mwaeckerlin/scratch` with the collected files, the defaults of every variable, `USER ldap`, the volumes, the health check and `ENTRYPOINT ["/usr/bin/init"]` |

### 5.2 Start Program

`init.cpp` reads every variable into `Config` in `read_config()`, which throws `invalid <VARIABLE>` for a value it cannot use. `slapd_conf()` builds the configuration, `restore_or_backup()` runs before the server starts, `bind_result()` implements the bind for the health check and for waiting until the administrator can bind.

## 6. Runtime View

### 6.1 Start

![Start](openldap-start.svg)

<details>
<summary>PlantUML source</summary>

```plantuml
@startuml openldap-start
participant "Docker" as docker
participant "/usr/bin/init" as init
database "volumes" as vol
participant "slapadd or slapcat" as tools
participant "slapd" as slapd
participant "ldapmodify" as modify
docker -> init : start
init -> init : read_config(), stop on an invalid value
init -> vol : password from PASSWORD, /etc/ldap/password, or generated
init -> vol : write /etc/ldap/slapd.conf
alt one *data.ldif in /var/restore
  init -> tools : slapadd into /var/lib/ldap/.restore
  init -> vol : replace data.mdb, move the file to /var/backups
else existing directory
  init -> tools : slapcat to /var/backups/<date>-startup-data.ldif
end
init -> slapd : slapd -d DEBUG -h ldap:/// ldapi:// [ldaps:///]
init -> modify : INIT_SCRIPT, then INIT_LDIF, once the administrator can bind
docker -> init : SIGTERM
init -> slapd : SIGTERM
@enduml
```

</details>

A failed backup, a failed restore or two files to restore end the start with a message; the directory in `/var/lib/ldap` is not touched by a failed restore.

### 6.2 Health Check

Docker runs `/usr/bin/init --healthcheck` every 30 seconds; it binds as `cn=admin,<base>` with `PASSWORD` or the stored password and succeeds only on the LDAP result `success`.

## 7. Deployment View

![Deployment](openldap-deployment.svg)

<details>
<summary>PlantUML source</summary>

```plantuml
@startuml openldap-deployment
left to right direction
node "Docker host" {
  component "openldap\nmwaeckerlin/openldap" as ldap
  database "/etc/ldap" as config
  database "/var/lib/ldap" as data
  database "/var/backups" as backups
  database "/var/restore" as restore
  database "/ssl" as ssl
}
component "[[#directory-clients Directory clients]]" as clients
clients --> ldap : 389 and 636 on 127.0.0.1 or BIND_ADDRESS
ldap --> config
ldap --> data
ldap --> backups
ldap --> restore
ldap --> ssl
@enduml
```

</details>

Every volume belongs to uid 102. The [CI service](#ci-service) builds the image natively for amd64 and arm64 with the shared workflow of `mwaeckerlin/scratch` and publishes it in the [container registry](#container-registry).

## 8. Cross-cutting Concepts

### 8.1 Configuration

The variables and their defaults are listed in the README and set as `ENV` in the runtime image. `CUSTOM_SCHEMA` and `INIT_LDIF` are written to `/run/openldap/custom.schema` and `/run/openldap/init.ldif`, so they need no mount; `CUSTOM_SCHEMAS` and `INIT_SCRIPT` read files that a derived image adds.

### 8.2 Security

- Every value is checked before it is written into `slapd.conf`: a line break, which would add directives, stops the start; `CUSTOM_SCHEMA` takes only schema definitions, so it cannot add `include` or `rootpw`.
- The default access rules let authenticated users read the directory and change their own entry. Anonymous clients can authenticate but cannot search the directory.
- The administrator password reaches `slappasswd` and `ldapmodify` through the file `/run/openldap/secret`, never on a command line; `slapd.conf` holds the `{SSHA}` hash.
- TLS 1.2 or newer, ciphers `HIGH:!aNULL:!MD5:!RC4`.

### 8.3 Persistence

`/var/lib/ldap` holds `data.mdb`, and `/etc/ldap` holds the generated `slapd.conf` and password. `/var/backups` holds backups from non-restoring starts and successfully restored LDIF files. `/var/restore` supplies a pending restore; `/ssl` holds certificates.

### 8.4 Logging

slapd logs to the container log with the level `DEBUG`, default `256` (`stats`); the start program writes its steps with the prefix `****`.

## 9. Architecture Decisions

| Decision | Reason |
| --- | --- |
| a static start program in C++ | the runtime base has no shell; the family starts `mwaeckerlin/redis` and the mail images the same way |
| `slapd.conf` written on every start | every variable takes effect with a restart, and no state of the configuration is kept apart from the variables |
| restore into a separate directory | the old image deleted the database before it tried the restore and started empty when the file was broken |
| the default access rules applied | a typing error in the old image (`ENV ACCESS RULES`) dropped them, so anonymous clients could read the whole directory |
| no replication | the code for it had no effect since the move to Alpine in 2018 and was removed |

## 10. Quality Requirements

| Quality goal | Measured by |
| --- | --- |
| Security | `tests/image-contract.sh` (no shell), `tests/config-validation.sh` (every unusable value refused), the access rule and TLS tests of `tests/run.sh`, `tests/compose-contract.sh` (ports on the loopback address) |
| Data safety | the backup and restore tests of `tests/run.sh`, with a broken file and with two files |
| Compatibility | `tests/run.sh` with `example/init.ldif`, `example/schemas/` and both certificate layouts |

[TESTS.md](TESTS.md) lists every test with the feature it covers.

## 11. Risks and Technical Debt

- **Database format:** a new version of the [directory server](#directory-server) can change it; the upgrade goes through an LDIF export, and the README describes how a later export goes back into the old image.
- **Volumes of the old image** belong to the uid its user had there; the server as uid 102 cannot change the owner, so the operator hands them over with `chown -R 102:102`.
- **`network_mode: host`** or a runtime that keeps ports below 1024 for root needs `net.ipv4.ip_unprivileged_port_start=0`.

## 12. Glossary

### 12.1 Logical Designations

<table>
<thead>
<tr><th>Logical designation</th><th>Description</th><th>Company in the UK</th><th>Company in Switzerland</th></tr>
</thead>
<tbody>
<tr><td><a id="directory-server"></a>Directory server</td><td>the LDAP server software of the image, OpenLDAP: <code>slapd</code>, its tools and modules</td><td colspan="2">OpenLDAP Project</td></tr>
<tr><td><a id="package-repository"></a>Package repository</td><td>delivers the packages of the directory server and of the base images, Alpine Linux</td><td colspan="2">Alpine Linux</td></tr>
<tr><td><a id="source-hosting"></a>Source hosting</td><td>hosts this repository, GitHub</td><td colspan="2">GitHub, Inc.</td></tr>
<tr><td><a id="ci-service"></a>CI service</td><td>builds, tests and publishes the image, GitHub Actions</td><td colspan="2">GitHub, Inc.</td></tr>
<tr><td><a id="container-registry"></a>Container registry</td><td>serves the published image and the parent images, Docker Hub</td><td colspan="2">Docker, Inc.</td></tr>
<tr><td><a id="certificate-authority"></a>Certificate authority</td><td>issues the certificate in <code>/ssl</code>, for example Let's Encrypt through certbot</td><td colspan="2">chosen by the operator</td></tr>
<tr><td><a id="directory-clients"></a>Directory clients</td><td>applications that read and write the directory, for example <code>mwaeckerlin/lam</code>, Nextcloud, mail servers, Samba, SSH</td><td colspan="2">chosen by the operator</td></tr>
</tbody>
</table>

### 12.2 Terms

| Term | Meaning |
| --- | --- |
| base | the root of the directory, `dc=` per part of `DOMAIN` |
| administrator | `cn=admin,<base>`, may read and write everything |
| LDIF | the text format of `slapcat` exports and of `INIT_LDIF` |
| `*data.ldif` | a file in `/var/restore` whose name ends in `data.ldif`, restored on the next start |
