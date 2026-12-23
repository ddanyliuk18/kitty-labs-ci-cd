# What this would cost rented

The same shape as the stack in `terraform/`:

- a load balancer in front;
- two small machines for the two web copies;
- a managed PostgreSQL instead of a container with a volume.

Priced at **DigitalOcean**, where I have no account. Nothing was signed up for, bought or deployed.

- **Prices checked:** 2026-12-22, from the public pages linked below (fetched 01:17 UTC).
- **Region:** Frankfurt (FRA1). The pricing pages list no per-region differences, so the region does not change these numbers.
- **Currency:** USD, before tax.
- **Hours:** 730 in the month, with no user traffic at all.

| resource | configuration | list price | for 730 h |
| --- | --- | --- | --- |
| Load balancer | Regional HTTP load balancer, 1 node | $12.00 per month per node | **$12.00** |
| Web copy 1 | Basic Droplet, Regular CPU: 1 vCPU, 1 GiB, 25 GiB SSD, 1,000 GiB transfer | $0.00893 /h, $6.00 /mo | **$6.00** |
| Web copy 2 | the same | $0.00893 /h, $6.00 /mo | **$6.00** |
| Database | Managed PostgreSQL, Standard edition, single node: 1 vCPU, 1 GiB, 10 GiB storage | $0.02254 /h, $15.15 /mo | **$15.15** |
| **Total** | | | **$39.15 a month** |

**The most expensive single line is the managed database, at $15.15.** That is more than the load balancer, and more than either machine, for a database that holds nothing yet. It is the price of somebody else doing the backups, the patching and the restarts. On the course server, that is a `postgres:16-alpine` container and a volume, and nobody does any of it.

## Assumptions, and what is not in the total

- **Monthly cap.**
  - The Droplets page says bundled plans "have a monthly cap, so you'll never pay more than the flat monthly price for that plan".
  - The database's hourly price × 672 h is its monthly price ($0.02254 × 672 = $15.15), which points to the same cap.
  - Billed without a cap, 730 h would cost $6.52 per Droplet and $16.45 for the database.
  - Total without caps: about **$41.49**, with the load balancer still at $12.00 because its page gives no hourly rate.
- **No high availability.** A highly available PostgreSQL needs a 2 GiB primary node plus a matching standby node, at $30.00 per month each per the PostgreSQL pricing docs. That is $60.00 for the database alone, and the total becomes $84.00.
- **One load balancer node.** That is the minimum. Each extra node is another $12.00.
- **Not included:**
  - Droplet backups: 20% (weekly) or 30% (daily) of the Droplet price, so $1.20–$1.80 per Droplet.
  - Snapshots: $0.06 per GB per month.
  - Extra database storage: $0.215 per GiB per month.
  - Transfer beyond the included allowance. That rate is not on the pages I captured, and with no traffic it is $0.
  - Tax: DigitalOcean applies it by the account's tax location.
- **Included in the list price:**
  - The database's daily backups and 7-day point-in-time recovery.
  - Transfer between the database and the Droplets, which per the docs "does not count against your bandwidth billing transfer allowance".
- **The docs and the pricing page differ slightly.** The PostgreSQL docs say single-node clusters "begin at $15.00 per month". The pricing page lists $15.15. The table uses the pricing page.

## Sources

- Load balancers, pricing page: <https://www.digitalocean.com/pricing/load-balancers>
- Load balancers, pricing docs ("Regional HTTP load balancers cost $12.00 per month per node"): <https://docs.digitalocean.com/products/networking/load-balancers/details/pricing/>
- Droplets, with the Basic Regular table, the monthly-cap FAQ and backup pricing: <https://www.digitalocean.com/pricing/droplets>
- Managed databases, PostgreSQL Standard table: <https://www.digitalocean.com/pricing/managed-databases>
- PostgreSQL pricing docs (single node, HA, storage, backups, transfer): <https://docs.digitalocean.com/products/databases/postgresql/details/pricing/>
