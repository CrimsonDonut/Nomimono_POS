# NOMI POS

## Setup (needs PHP 8.1+ with pdo_pgsql, and PostgreSQL)
    createdb -U postgres nomi
    psql -U postgres -d nomi -f database/nomi_schema_updated.sql
    psql -U postgres -d nomi -f database/nomi_backend_additions.sql
    psql -U postgres -d nomi -f database/nomi_seed.sql
    cp .env.example .env
    php -S localhost:8000 -t public

## Test cases and QA checklist
(Quality Analyst)
