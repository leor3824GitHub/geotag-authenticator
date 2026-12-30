# GeoTag Authenticator

An open-source, read-only tool for checking photos of Philippine public infrastructure projects. It uses signed captures and perceptual hashing rather than easily forged EXIF metadata.

> **Disclaimer:** This software is an independent civic-tech verification utility. It is **not** an official portal or audit determination of COA, DBM, DPWH, or any Philippine government agency. Status labels indicate technical evidence checks, not legal findings of fraud.

## Quick start

Requires Docker.

```bash
docker compose up --build api            # http://localhost:8000 (API docs at /docs)
docker compose run --build --rm test     # run the tests
```

The bundled projects are synthetic. Local development runs with `ATTESTATION_MODE=dev`, so captures are labeled `MOCK_DEV` or `UNAVAILABLE` and never count toward a project's public status.

The backend and web verifier work. The Android [capture app](mobile/README.md) is built but not yet field-tested, and device attestation is not built. See the [project blueprint](geotag_authenticator_project_blueprint.md) for the design.

## Project data

The repository ships only synthetic projects. To work with real records, load a local copy of a source's public export. It stays on your machine under `data/`, which git ignores.

### Project DIME

Project records can come from [Project DIME](https://www.dime.gov.ph/) (Digital Information for Monitoring and Evaluation) of the Department of Budget and Management. Its dashboard exports projects, contracts and components as CSV files in a ZIP.

```bash
python backend/tools/import_dime.py data/DIME-public-export-....zip data/dime_seed.json
docker compose -f docker-compose.yml -f docker-compose.dime.yml up --build api
```

- Each imported project credits Project DIME and the export date, and links back to the source. The web verifier shows this on every project and capture page.
- Names, implementing offices and coordinates are copied as published. A cached copy can fall behind the source.
- Projects that DIME publishes without usable coordinates are listed under "No usable location" and are not on the map, unless their title gives coordinates.
- Some published pins are wrong, often at a district office instead of the site. The importer drops pins that clearly disagree with the title or crowd together, and those listed in [wrong_pins.csv](backend/tools/wrong_pins.csv). Other wrong pins remain. To report one, add its project code and the reason to that file.
- This tool reads exports downloaded by hand. It does not scrape DIME or write anything back.
- DIME data stays under DBM's terms. Do not commit exports or seed files built from them.
- Using DIME data does not make this tool an official DBM service. See the disclaimer above.

## Screenshots

The web verifier with the synthetic seed projects (no real project data):

| Find a project | Project page |
| --- | --- |
| ![Project search on a map of the Philippines](docs/screenshots/web-projects.png) | ![A synthetic project with its pin and project area](docs/screenshots/web-project.png) |

The Android capture app, at a simulated location:

| Projects nearby | Project card | Dark mode |
| --- | --- | --- |
| ![A map and list of nearby synthetic projects](docs/screenshots/app-nearby.png) | ![A synthetic project's record, with a Take photo button](docs/screenshots/app-project.png) | ![The same map and list in dark colors](docs/screenshots/app-dark.png) |

## License

Source code: [Apache-2.0](LICENSE). External project data stays under its publishers' terms: project records imported from Project DIME, Department of Budget and Management. Map data © OpenStreetMap contributors.
