# the image under test is passed by tests/docker-compose.yml: the build of this
# checkout, never the shared product tag
ARG IMAGE=mwaeckerlin/openldap
FROM ${IMAGE}
COPY example/init.ldif /var/init/init.ldif
COPY example/schemas /var/schemas
USER ldap
