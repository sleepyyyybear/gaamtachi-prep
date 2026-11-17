# Clinic research for the built-in list (checked 9 Nov 2026)

Purpose: fill `lib/content/clinics_seed.dart` with real entries so the Help card works offline on
first launch. **This is desk research from each clinic's own website, not a vetted list.** Nobody
has phoned these places. Before launch the team should call each one (is it open, is PrEP
given, who is it for, what does it cost, will it see someone anonymously) and the backend's
signed list should replace this one.

| In the app | Source | What the source says | Open questions |
|---|---|---|---|
| Phòng khám SHP, Bệnh viện Đại học Y Hà Nội. Tòa A5, 1 Tôn Thất Tùng, Đống Đa, Hà Nội. 0364 092 086. T2/T4/T5/T6 8:00–12:00 and 13:30–17:00, T3/T7 mornings, CN closed. PrEP. | [songhanhphuc.info notice](https://songhanhphuc.info/tintuc/thong-bao-ve-chuong-trinh-prep-mien-phi-tai-phong-kham-shp/), 15 Apr 2025 | Free PrEP programme: no charge for counselling, screening tests or the drug while enrolled. Hotline "0364.092.086 hoặc 094.194.1881". | The notice is 18 months old; page headers show other numbers. Is the free programme still running? Eligibility not stated. Second number 094 194 1881 not used. |
| Phòng khám cộng đồng Pride VN. 102 Huỳnh Thị Hai, P. Trung Mỹ Tây, TP.HCM. 0339 172 799. 8:00–20:00 daily. PEP, PrEP, HIV test. | [pridevn.com](https://pridevn.com/) | Lists HIV testing, PrEP and PEP (72 h). | Mixed prices on the page: "free PrEP, first visit 150,000đ" next to paid products and 12-month packages. Conditions unclear. Ward only; no district after the 2025 merger of wards. |
| Phòng khám Galant (private), 104 Trần Bình Trọng. 0943 108 138. 8:00–20:00 daily. PrEP, HIV test. | [galantclinic.com](https://galantclinic.com/prep-mien-phi?lang=cn) | Page states the free PrEP supply is paused ("tạm ngưng") because of the change in US aid; discounted PrEP, free HIV test, free re-exams; free programme needs a Vietnamese citizen ID. | Private, for-profit. Page gives the ward as both "P.1, Q5" and "P. Chợ Quán". Price not shown. |
| Phòng khám Galant (private), 15 Ngõ 143 Trung Kính, Cầu Giấy, Hà Nội. 0964 269 100. PrEP, HIV test. | same | same | Hours differ inside the page (9:00–20:00 vs 8:30–19:30), so the app says "call to ask". |

## Not used, and why
- Galant's second HCMC branch (96 Ngô Thị Thu Minh, Tân Bình, 0901 386 618): page contradicts itself on days (daily vs Mon–Sat).
- Hanoi Medical University Hospital's PrEP service, opened 22 May 2019 at 1 Tôn Thất Tùng ([VietNamNet](https://vietnamnet.vn/en/hanoi-has-one-more-facility-providing-prep-service-for-hiv-prevention-534156.html)): no phone or hours given; the SHP clinic above is on the same site.
- Public district health centres (HCDC says 39 HCMC facilities give PrEP: 23 district health centres, 2 hospitals, 14 private clinics: [HCDC](https://hcdc.vn/cdc-cac-tinh-tham-quan-mo-hinh-cung-cap-dich-vu-prep-tai-tphcm-6jci7R.html)). The page names only two clinics and gives no list. The official lists (VAAC, SK Connect "Địa chỉ PrEP") blocked automated reading, so **the team should copy the public list by hand**. That list is the right backbone of the signed directory, because it includes public health centres in every province, not only two cities.
- Nothing for Đà Nẵng, Cần Thơ, Hải Phòng or other provinces was confirmed.

## The hotline
Left as `[HOTLINE NUMBER]`. No national or community PrEP/HIV hotline was confirmed from an official page. Do not put a number in until someone has called it.

## Gaps this leaves
- Only Hanoi and HCMC, and only 1 non-private clinic per city.
- No "free or paid" field in the clinic record, so the app says nothing about cost. If cost matters to users (it does), add a field and a short, dated note, and keep it current.
- A private clinic in a non-profit app is a judgement call for the team. They are labelled "(tư nhân)" in the list.
