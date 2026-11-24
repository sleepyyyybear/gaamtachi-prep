# Gaâmtachi — Book and source candidates

Nov 22, 2026 · permission and provenance ledger

This is the canonical list of medical source material proposed for the Advisor corpus. It follows
`docs/SOURCES_AND_CRAWLER_SPEC.md` §1.3–§1.5. The companion file
`backend-go/corpus-books/SOURCES.md` records only sources that have been clinically reviewed and
converted. No book text is ingested from this file.

**Project rule:** Gaâmtachi is non-commercial. Tier A and Tier B are in scope; Tier C is notes only
and must never enter the corpus.

## Status values

| Status | Meaning |
| --- | --- |
| `cleared` | Licence and permission evidence are recorded; the source may be converted and ingested after clinical review. |
| `permission_requested` | A request has been sent; wait for the written reply. |
| `permission_denied` | Do not use. |
| `hold` | Needs an item-level check, permission, or a clinical update before use. |
| `notes_only` | Documented for outreach only; never ingest. |

A source is ingestable only when `permission_status` is `cleared`, its evidence file exists, and a
clinical reviewer has signed off. Evidence files live under `docs/permissions/`; create them when
replies or licence snapshots arrive. Paths below are the planned locations, not proof of permission.

## Record template

```json
{
  "slug": "where-there-is-no-doctor",
  "title": "Where There Is No Doctor",
  "publisher": "Hesperian Health Guides",
  "edition": "2025",
  "language": "en",
  "doc_type": "book",
  "source_url": "https://hesperian.org/books-and-resources/",
  "license": "Hesperian non-commercial terms; digital indexing and translation require written permission",
  "license_url": "https://hesperian.org/about/copyright-and-permissions/",
  "permission_status": "permission_requested",
  "permission_scope": "digital indexing; Vietnamese translation",
  "permission_evidence": "docs/permissions/hesperian-copyright-and-permissions-2026-11-22.md",
  "reviewer": "TBD",
  "review_date": "",
  "notes": "Do not ingest until written permission is recorded."
}
```

## Tier A — in scope, permission gates apply

| Slug | Title / publisher | Edition | Language | `doc_type` | Licence | Status | Scope | Evidence | Reviewer / date | Notes |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `where-there-is-no-doctor` | [Where There Is No Doctor](https://hesperian.org/books-and-resources/) — Hesperian Health Guides | 2025 | `en`, `vi` (older printings; confirm current) | `book` | Non-commercial copy/adapt with credit; written permission needed for digital format and translation ([terms](https://hesperian.org/about/copyright-and-permissions/), [policy](https://hesperian.org/open-copyright-policy/)) | `permission_requested` | digital indexing; Vietnamese translation | `docs/permissions/hesperian-copyright-and-permissions-2026-11-22.md` | TBD / — | 32 English chapter PDFs downloaded as reference copies; do not ingest until written permission is recorded. |
| `where-women-have-no-doctor` | [Where Women Have No Doctor](https://hesperian.org/books-and-resources/) — Hesperian Health Guides | 2023/2026 | `en`; `vi` unconfirmed | `book` | Same Hesperian terms; written permission needed for digital format and translation | `permission_requested` | digital indexing; Vietnamese translation | `docs/permissions/hesperian-copyright-and-permissions-2026-11-22.md` | TBD / — | 38 English chapter PDFs downloaded; Vietnamese availability not confirmed; do not ingest. |
| `facts-for-life` | Facts for Life — UNICEF/WHO/UNESCO/UNFPA/UNAIDS/WFP/World Bank | 4th ed., 2010 | `en`, `vi` (adaptation to confirm) | `book` | Cleared for non-commercial educational use with acknowledgement ([licence evidence](docs/permissions/facts-for-life-licence-2026-11-22.md)) | `cleared` | non-commercial educational use; credit required | `docs/permissions/facts-for-life-licence-2026-11-22.md` | TBD / — | English 4th edition downloaded. No Vietnamese adaptation found; confirm with UNICEF Vietnam before using a `vi` edition. |
| `promoting-community-mental-health` | [Promoting Community Mental Health](https://hesperian.org/books-and-resources/) — Hesperian Health Guides | 2025 | `en`; `vi` unconfirmed | `book` | Same Hesperian terms; written permission needed for digital format and translation | `permission_requested` | digital indexing; Vietnamese translation | `docs/permissions/hesperian-copyright-and-permissions-2026-11-22.md` | TBD / — | 15 English chapter PDFs downloaded; do not ingest until written permission is recorded. |
| `where-there-is-no-dentist` | [Where There Is No Dentist](https://languages.hesperian.org/pages/en/index.html) — Hesperian Health Guides | 2024 | `en`; `vi` unconfirmed | `book` | Same Hesperian terms; written permission needed for digital format and translation | `permission_requested` | digital indexing; Vietnamese translation | `docs/permissions/hesperian-copyright-and-permissions-2026-11-22.md` | TBD / — | Everyday dental self-care manual; 14 English chapter PDFs downloaded, not ingested. |
| `a-book-for-midwives` | [A Book for Midwives](https://languages.hesperian.org/pages/en/index.html) — Hesperian Health Guides | 2026 | `en`; `vi` unconfirmed | `book` | Same Hesperian terms; written permission needed for digital format and translation | `permission_requested` | digital indexing; Vietnamese translation | `docs/permissions/hesperian-copyright-and-permissions-2026-11-22.md` | TBD / — | Pregnancy, birth and newborn care; 32 English chapter PDFs downloaded, not ingested. |
| `disabled-village-children` | [Disabled Village Children](https://languages.hesperian.org/pages/en/index.html) — Hesperian Health Guides | 2025 | `en`; `vi` unconfirmed | `book` | Same Hesperian terms; written permission needed for digital format and translation | `permission_requested` | digital indexing; Vietnamese translation | `docs/permissions/hesperian-copyright-and-permissions-2026-11-22.md` | TBD / — | Practical disability care; 72 English chapter PDFs downloaded, not ingested. |
| `epilepsy-and-seizures` | [Epilepsy and Seizures](https://en.hesperian.org/hhg/Epilepsy_and_Seizures) — Hesperian Health Guides | 2026 | `en`; `vi` unconfirmed | `book` | Same Hesperian terms; written permission needed for digital format and translation | `permission_requested` | digital indexing; Vietnamese translation | `docs/permissions/hesperian-copyright-and-permissions-2026-11-22.md` | TBD / — | Plain-language community epilepsy guide; 14 English chapter PDFs downloaded, not ingested. |

## Tier B — in scope, item-level checks

| Slug | Title / publisher | Edition | Language | `doc_type` | Licence | Status | Scope | Evidence | Reviewer / date | Notes |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `who-hiv-sti-prep-patient-materials` | WHO HIV/STI/PrEP patient materials — WHO | current | `en`, `vi` | `education` | `CC BY-NC-SA 3.0 IGO`; credit WHO, no endorsement, share adaptations under the same licence ([licence evidence](docs/permissions/who-cc-by-nc-sa-3.0-igo.md)) | `cleared` | per item; non-commercial | `docs/permissions/who-cc-by-nc-sa-3.0-igo.md` | TBD / — | Two English PrEP items downloaded; record each item's exact URL before conversion. |
| `cdc-nih-prep-hiv-sti` | CDC/NIH PrEP, HIV and STI brochures — CDC/NIH | current | `en` | `education` | Mostly US public domain; check third-party images and text ([licence evidence](docs/permissions/cdc-nih-public-domain.md)) | `cleared` | per item | `docs/permissions/cdc-nih-public-domain.md` | TBD / — | Three public-domain PrEP brochures downloaded; keep the NYC Health acknowledgement. |
| `medlineplus-healthreach` | MedlinePlus / HealthReach handouts — NLM | current | `en` | `education` | NLM content is usually public domain; confirm each item | `hold` | item-level check before clearing | `docs/permissions/nlm-public-domain.md` | TBD / — | Do not ingest until each item is checked. |
| `vaac-moh-vietnamese-guides` | VAAC / Ministry of Health Vietnamese guides — VAAC/MoH | 2010 and later | `vi` | `guideline` | Government text; permission and clinical update required | `hold` | permission; clinical update | `docs/permissions/vaac-moh-2026-11-22.md` | TBD / — | The 2010 home-care guide is dated and written for health workers. |
| `nhs-patient-information` | [NHS patient information](https://www.nhs.uk/conditions/) — NHS / Department of Health and Social Care | current | `en` | `education` | `OGL v3.0` for NHS Website Content except specified third-party content ([licence evidence](docs/permissions/nhs-ogl-v3.md)) | `cleared` | text-only pages; exclude logos, images and third-party content; attribution required | `docs/permissions/nhs-ogl-v3.md` | TBD / — | Generic everyday conditions and healthy-living guidance. Record each page URL before conversion. |
| `cdc-plain-language-patient-education` | CDC plain-language patient education — CDC | current | `en` | `education` | Mostly US public domain; check third-party images and text ([licence evidence](docs/permissions/cdc-nih-public-domain.md)) | `cleared` | per item | `docs/permissions/cdc-nih-public-domain.md` | TBD / — | Generic everyday topics such as cold/flu, blood pressure and diabetes. Not downloaded; record exact URLs before conversion. |

## Tier C — notes only, never ingest

| Slug | Title / publisher | Edition | Language | `doc_type` | Licence | Status | Scope | Evidence | Reviewer / date | Notes |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `openstax-anatomy-pharmacology` | OpenStax Anatomy/Pharmacology — OpenStax | current | `en` | `book` | `CC BY-NC-SA`, but the terms explicitly prohibit LLM/generative-AI ingestion without written permission | `notes_only` | none | — | TBD / — | Notes only; never ingest. |
| `where-there-is-no-psychiatrist` | Where There Is No Psychiatrist — RCPsych | 2018 | `en` | `book` | `CC BY-NC-ND`; ask `permissions@rcpsych.ac.uk` about indexing/embedding and Vietnamese translation | `notes_only` | none | — | TBD / — | Notes only; never ingest. |
| `commercial-all-rights` | Merck Manual Consumer Version; commercial Vietnamese health books; hospital-published books | various | `en`, `vi` | `book` / `education` | All rights reserved | `notes_only` | none | — | TBD / — | Notes only; never ingest. |
| `sti-navi-2025` | [性感染症ナビ（電子版）](https://store.isho.jp/search/detail/productId/2506927350) — 診断と治療社 | 2025 | `ja` | `book` | All rights reserved; paid e-book, PDF viewer only | `notes_only` | none | — | TBD / — | Covers syphilis, gonorrhoea, chlamydia, Doxy-PEP/PrEP, HIV, HPV, mpox and gender care. Ask/pay for digital indexing and Vietnamese translation. |
| `sti-mikata-kangaekata-2024` | [性感染症のみかた，考えかた](https://chugaiigaku.jp/np/isbn/9784498021525/) — 中外医学社 | 2024 | `ja` | `book` | All rights reserved; ¥2,970 print/ebook | `notes_only` | none | — | TBD / — | Primary-care sexual health handbook with HIV and PrEP impact. Commercial licence needed. |
| `sti-nine-stories-2023` | [STIのナインストーリーズ](https://store.isho.jp/search/detail/productId/2306277450) — 南江堂 | 2023 | `ja` | `book` | All rights reserved; ¥3,960 print/ebook | `notes_only` | none | — | TBD / — | Case-based primary-care STI guide covering syphilis, HIV, gonorrhoea and chlamydia. Ask/pay. |
| `neronde-yomeru-sti-2023` | [ねころんで読める性感染症](https://store.medica.co.jp/item/302190280) — メディカ出版 | 2023 | `ja` | `book` | All rights reserved; ¥2,200 | `notes_only` | none | — | TBD / — | Patient-friendly STI prevention and consultation guide; commercial licence needed. |
| `harrisons-internal-medicine-22e` | [Harrison's Principles of Internal Medicine, 22nd Edition](https://accessmedicine.mhmedical.com/book.aspx?bookid=3541) — McGraw Hill | 2025 | `en` | `book` | All rights reserved; subscription/print | `notes_only` | none | — | TBD / — | Broad internal-medicine reference; high commercial licensing cost. Ask/pay before any use. |
| `commercial-primary-care-references-2026` | Current Medical Diagnosis & Treatment 2026; Conn's Current Therapy 2026; Ferri's Clinical Advisor 2026; 5 Minute Clinical Consult 2027 — McGraw Hill / Wolters Kluwer | 2026 | `en` | `book` | All rights reserved; commercial clinical references | `notes_only` | none | — | TBD / — | Examples from the [MSU medical ebook guide](https://libguides.lib.msu.edu/medicalebooks) and [Wolters Kluwer catalogue](https://www.lww.co.uk/medical/reference); ask/pay per title. |
| `mosbys-medical-dictionary-12e` | [Mosby's Medical Dictionary, 12th Edition](http://shop.elsevier.com/books/subjects/health/medicine/medical-reference) — Elsevier | current | `en` | `book` | All rights reserved; commercial reference | `notes_only` | none | — | TBD / — | Terminology only; low priority for Advisor answers. |
| `vietnamese-hiv-drug-resistance-handbook-2024` | [Sổ tay kiến thức về HIV kháng thuốc](https://www.acc.jihs.go.jp/pdf/VN_KnowledgeBook.pdf) — Cục Phòng chống HIV/AIDS, Bệnh viện Bệnh Nhiệt đới Trung ương, ACC/NCGM, Nhà xuất bản Y học | 2024 | `vi` | `book` | Published by Nhà xuất bản Y học; copyright terms not stated in the PDF, so treat as all rights reserved until written permission is obtained | `notes_only` | none | — | TBD / — | Highly relevant Vietnamese HIV drug-resistance handbook. Ask NXB Y học and contributing agencies for digital indexing and reuse permission. |
| `fundamentals-of-hiv-medicine-2025` | [Fundamentals of HIV Medicine 2025](https://academic.oup.com/book/60691) — Oxford University Press / AAHIVM | 2025 | `en` | `book` | All rights reserved; subscriber/purchase access | `notes_only` | none | — | TBD / — | Print ISBN `9780197812631`, online ISBN `9780197812662`. Includes an STI chapter; ask/pay for digital indexing. |
| `primary-care-7e` | [Primary Care, 7th Edition](https://evolve.elsevier.com/cs/product/9780323937023?role=faculty) — Elsevier | 2025 | `en` | `book` | All rights reserved, including text/data mining and AI training | `notes_only` | none | — | TBD / — | ISBN `9780323937023`, list price $168.99. Explicit AI-training reservation; never ingest without written licence. |
| `care-of-people-living-with-hiv-2024` | [Care of People Living with HIV: Contemporary Issues, An Issue of Nursing Clinics, Volume 59-2](https://shop.elsevier.com/books/care-of-people-living-with-hiv-contemporary-issues-an-issue-of-nursing-clinics/mcgee/978-0-443-13053-3) — Elsevier | 2024 | `en` | `book` | All rights reserved; commercial journal-style book issue | `notes_only` | none | — | TBD / — | Editor Kara S. McGee. Ask/pay before any digital indexing. |
| `principles-of-medicine-in-africa-2025` | [Principles of Medicine in Africa](https://resolve.cambridge.org/core/services/aop-cambridge-core/content/view/6C1875FCFA99C3A23F973148C676CA2F/9781316511435c25_329-358.pdf/sexually-transmitted-infections.pdf) — Cambridge University Press | 2025 | `en` | `book` | All rights reserved; publisher textbook | `notes_only` | none | — | TBD / — | Evidence link is the STI chapter (pp. 329–358); consider the full book only with written licence. |
| `hiv-sti-prevention-research-springer-2025` | [Prevention Science & Targeted Methods for HIV/STI Research with Black Sexual Minority Men](https://link.springer.com/book/10.1007/978-3-031-85130-8) — Springer | 2025 | `en` | `book` | Exclusive licence to Springer Nature Switzerland AG; all rights reserved | `notes_only` | none | — | TBD / — | Research methods, not clinical guidance; low priority. eBook ISBN `978-3-031-85130-8`. |
| `mayo-family-health-book-5e` | [Mayo Clinic Family Health Book, 5th Edition](https://mcpress.mayoclinic.org/product/mayo-clinic-family-health-book) — Mayo Clinic Press | 2018 | `en` | `book` | All rights reserved; $49.95 hardcover/eBook | `notes_only` | none | — | TBD / — | Archetypal everyday family medical reference; ISBN `9781945564024`. Ask/pay before any digital indexing. |
| `mayo-guide-to-self-care-7e` | [Mayo Clinic Guide to Self-Care, 7th Edition](https://catalog.ocls.org/Record/.b22911571) — Mayo Clinic | 2017 | `en` | `book` | All rights reserved; commercial self-care guide | `notes_only` | none | — | TBD / — | ISBN `9781893005594`. Library catalogue record used as catalogue evidence only; verify publisher terms. |
| `ama-family-medical-guide-4e` | [American Medical Association Family Medical Guide, 4th Edition](https://turnerpublishing.com/products/american-medical-association-family-medical-guide-4th-edition) — Turner Publishing / AMA | 2004 | `en` | `book` | All rights reserved; $55.99 | `notes_only` | none | — | TBD / — | ISBN `9780471269113`; dated but a well-known home medical reference. Ask/pay before any use. |

## Downloaded raw files

These files are in the gitignored `backend-go/corpus-books/raw/` area. They are reference copies for
review only; none has been converted or ingested.

| Source | Local path | Download URL | Licence |
| --- | --- | --- | --- |
| Facts for Life, 4th ed. (EN) | `backend-go/corpus-books/raw/facts-for-life/Facts_for_Life_4th_edition_EN.pdf` | https://www.unicef.org/madagascar/media/1206/file/Facts%20for%20life%20(EN).pdf | Non-profit reproduction with acknowledgement |
| WHO implementation tool for PrEP, 2024 | `backend-go/corpus-books/raw/who-prep/who-implementation-tool-for-prep-2024.pdf` | https://files-hivpreventioncoalition.unaids.org/gpc/attachments/who-implementation-tool-for-pre-exposure-prophylaxis-prep-of-hiv-infection-0.pdf | `CC BY-NC-SA 3.0 IGO` |
| WHO differentiated and simplified PrEP, 2022 | `backend-go/corpus-books/raw/who-prep/who-differentiated-simplified-prep-2022.pdf` | https://iris.who.int/server/api/core/bitstreams/403d040e-e4d4-43e2-8501-04c0de6eaa8b/content | `CC BY-NC-SA 3.0 IGO` |
| CDC PrEP Medication Guide, 2022 | `backend-go/corpus-books/raw/cdc/cdc-prep-medication-guide-2022.pdf` | https://stacks.cdc.gov/view/cdc/158708/cdc_158708_DS1.pdf | Public Domain |
| CDC PrEP and PEP, 2022 | `backend-go/corpus-books/raw/cdc/cdc-prep-and-pep-2022.pdf` | https://stacks.cdc.gov/view/cdc/158470/cdc_158470_DS1.pdf | Public Domain |
| CDC Clinicians' Quick Guide: What Is HIV PrEP?, 2022 | `backend-go/corpus-books/raw/cdc/cdc-prep-clinicians-quick-guide-2022.pdf` | https://stacks.cdc.gov/view/cdc/158728/cdc_158728_DS1.pdf | Public Domain |
| Hesperian — Where There Is No Doctor (EN, 32 PDFs) | `backend-go/corpus-books/raw/hesperian/where-there-is-no-doctor/` | https://languages.hesperian.org/pages/en/pdf.html | Non-commercial copy/adapt with credit; digital use requires written permission |
| Hesperian — Where Women Have No Doctor (EN, 38 PDFs) | `backend-go/corpus-books/raw/hesperian/where-women-have-no-doctor/` | https://languages.hesperian.org/pages/en/pdf.html | Non-commercial copy/adapt with credit; digital use requires written permission |
| Hesperian — Promoting Community Mental Health (EN, 15 PDFs) | `backend-go/corpus-books/raw/hesperian/promoting-community-mental-health/` | https://languages.hesperian.org/pages/en/pdf.html | Non-commercial copy/adapt with credit; digital use requires written permission |
| Hesperian — Where There Is No Dentist (EN, 14 PDFs) | `backend-go/corpus-books/raw/hesperian/where-there-is-no-dentist/` | https://languages.hesperian.org/pages/en/pdf.html | Non-commercial copy/adapt with credit; digital use requires written permission |
| Hesperian — A Book for Midwives (EN, 32 PDFs) | `backend-go/corpus-books/raw/hesperian/a-book-for-midwives/` | https://languages.hesperian.org/pages/en/pdf.html | Non-commercial copy/adapt with credit; digital use requires written permission |
| Hesperian — Disabled Village Children (EN, 72 PDFs) | `backend-go/corpus-books/raw/hesperian/disabled-village-children/` | https://languages.hesperian.org/pages/en/pdf.html | Non-commercial copy/adapt with credit; digital use requires written permission |
| Hesperian — Epilepsy and Seizures (EN, 14 PDFs) | `backend-go/corpus-books/raw/hesperian/epilepsy-and-seizures/` | https://languages.hesperian.org/pages/en/pdf.html | Non-commercial copy/adapt with credit; digital use requires written permission |
| Hesperian — provenance manifest | `backend-go/corpus-books/raw/hesperian/MANIFEST.tsv` | https://languages.hesperian.org/pages/en/pdf.html | Catalogue URL, download URL, size and SHA256 for each of the 217 files |

One catalogue link for *A Book for Midwives* was stale (`en_midw_2026_bm.pdf`); the equivalent
`en_midw_2026_ob.pdf` was downloaded, and both URLs are recorded in the manifest.

Not downloaded: paid full-book PDFs from the Hesperian store (only the publisher’s free chapter
PDFs were saved as reference copies), a Vietnamese *Facts for Life* edition (none found in this
search), NHS/CDC generic topic pages (ledger-only until item URLs are recorded), and all Tier C
rows above (commercial/all-rights; ask/pay first). The topic searches also surfaced open-access
WHO and Policy Press PrEP/STI materials that belong in Tier B rather than Tier C; add them only
after an item-level licence check.

## Maintenance

1. The permissions owner updates a row here first: status, scope, evidence path, reviewer, date.
2. Store the written reply or licence snapshot under `docs/permissions/`.
3. Only then add a manifest under `backend-go/corpus-books/manifests/` and record the converted
   output in `backend-go/corpus-books/SOURCES.md`.
4. The clinical reviewer signs off the source text and the prompt precedence rule; record the
   reviewer and date in `SOURCES.md`.
5. Do not commit raw books or generated book text.
