# Larkspur Playhouse

A practice web application for black-box penetration testing. Larkspur Playhouse is a small theatre with two stages. Its website sells seats, looks after its members and helps the company run each night.

> **Do not open `Solutions.md`, `tests/`, `app/`, `Dockerfile` or `docker-compose.yml` before you finish.** They contain the answers or give away how the site is built. This file does not.

## Run it

You need Docker with the Compose plugin.

```bash
cd /home/kali/PTLAB/CHRIS-LAB/larkspur-playhouse
docker compose up -d             # start (the first start builds it)
docker compose stop              # stop, keep data
./reset.sh                       # restore the original data
```

Open <http://127.0.0.1:8120> on the lab machine, or `http://<lab machine IP>:8120` from another computer. To use another port, set `APP_PORT`, for example `APP_PORT=8125 docker compose up -d`.

Show dates are set when the data is created and run for about ten weeks. Run `./reset.sh` if the listing looks empty.

## Your account

| Role | Email | Password |
|---|---|---|
| Member | `nell.ashby@mail.example` | `Velvet-Row-Seven` |

You can also create accounts of your own. No email leaves the lab. Card payments are pretend: use any test card number, such as `4242 4242 4242 4242`, with a future expiry date.

## What the site does

- **Public:** shows and dates, seat plan, basket and offers, archive, seat plaques, contact form, service status
- **Members:** tickets, orders, letters, calendar check, details, password and two-step sign-in
- **Company:** a staff area for the people who run the building

## Engagement brief

| Item | Detail |
|---|---|
| Type | Black-box web application test |
| In scope | Everything served on port 8120 |
| Out of scope | The host, Docker itself and every other lab on this machine |
| Findings | 26 |
| Suggested time | Two sessions of four hours |

**Goals**

1. Map the application, including the parts that are not linked.
2. Test it as a visitor, as a member, and with any further access you gain.
3. Record each finding with evidence, impact and a fix.
4. Work out how separate findings combine.

**Rules**

- Automated tools are allowed. Keep to about 40 requests at a time.
- If you break something, run `./reset.sh`.
- Do not read the source, the container file system or the container environment from the host.

## Report template

For each finding: title, OWASP Top 10:2025 category, CWE, affected location, steps to reproduce, evidence, impact, severity, recommendation.

## Safety

The application is insecure on purpose. Keep it on your own machine or a private lab network, and never put real data in it.
