# Backend nghiệp vụ vận hành – xe vào, xe ra, tính phí, thanh toán

Tài liệu kỹ thuật cho phần backend phục vụ nhân viên bãi xe (UC002–UC005 và chuyển ngoại lệ cho quản lý).
Phần quy trình theo góc nhìn người dùng nằm ở [HUONG_DAN.md](HUONG_DAN.md#3-quy-trình-nghiệp-vụ); tài liệu này
mô tả cách cài đặt bên trong: API, ràng buộc dữ liệu, xử lý đồng thời và cách tính phí.

| File | Nội dung |
|---|---|
| `backend/app/api/sessions.py` | API lượt gửi: nhận xe, tra cứu, xe ra, huỷ tính phí, thanh toán |
| `backend/app/services.py` | Hàm dùng chung: đếm chỗ, khoá loại xe, chọn bảng giá, tính thời lượng và phí |
| `backend/app/api/incidents.py` | API yêu cầu xác minh ngoại lệ |
| `backend/tests/test_sessions.py` | Test tích hợp cho các API trên |

---

## 1. Trạng thái của lượt gửi

```
            POST /check-in            POST /{id}/checkout                 POST /{id}/pay
  (không) ────────────────► ACTIVE ─────────────────────► PENDING_PAYMENT ──────────────► COMPLETED
                              ▲                                 │
                              └──── POST /{id}/cancel-checkout ─┘
```

| Trạng thái | Ý nghĩa | Chiếm chỗ? |
|---|---|---|
| `ACTIVE` | Xe đang trong bãi | Có |
| `PENDING_PAYMENT` | Đã xác định giờ ra và số tiền, chờ nhân viên xác nhận thu tiền | Có |
| `COMPLETED` | Đã thu tiền, xe đã ra | Không |

`SessionStatus.OCCUPYING = (ACTIVE, PENDING_PAYMENT)` được dùng chung cho mọi chỗ cần đếm xe trong bãi,
nên xe đang chờ thanh toán vẫn giữ chỗ cho tới khi giao dịch được lưu (BR03).

Mỗi API chỉ chấp nhận đúng trạng thái đầu vào của nó:

| API | Trạng thái hợp lệ | Sai trạng thái |
|---|---|---|
| `checkout` | `ACTIVE`, `PENDING_PAYMENT` (tính lại phí) | `SESSION_NOT_ACTIVE` (409) |
| `cancel-checkout` | `PENDING_PAYMENT` | `INVALID_STATE` (409); người khác người đã tính phí (trừ quản lý) → `FORBIDDEN` (403) |
| `pay` | `PENDING_PAYMENT` | `ALREADY_PAID` nếu đã `COMPLETED`, ngược lại `INVALID_STATE` (409) |

---

## 2. API

Mọi API yêu cầu header `Authorization: Bearer <token>`; nhân viên và quản lý đều được gọi (riêng
`/incidents/{id}/resolve` chỉ quản lý). Lỗi trả về dạng `{"error": {"code", "message", "details"}}`.

### 2.1. Nhận xe – `POST /api/sessions/check-in`

```json
{ "plate_number": "30A-123.45", "vehicle_type_id": 2, "note": "" }
```

Thứ tự xử lý trong `check_in()`:

1. `normalize_plate()` → biển số hiển thị (`30A-123.45`) và khoá so khớp `plate_key` (`30A12345`). Sai
   định dạng `^\d{2}[A-Z]{1,2}\d{4,6}$` → `INVALID_PLATE`.
2. `lock_vehicle_type()` khoá dòng loại xe (`SELECT … FOR UPDATE`). Không tồn tại hoặc đã ngừng →
   `INVALID_VEHICLE_TYPE`.
3. Biển số đã có lượt `ACTIVE`/`PENDING_PAYMENT` → `DUPLICATE_ACTIVE_SESSION` (kèm lượt đang tồn tại).
4. `occupied_count()` ≥ sức chứa → `LOT_FULL` (409).
5. Tạo lượt, `flush()` để có `id`, sinh mã `LG` + `yyMMdd` (theo giờ Việt Nam) + `id` 6 chữ số, `commit()`.

Kết quả `201`:

```json
{
  "session": { "id": 125, "code": "LG261203000125", "plate_number": "30A-123.45",
               "vehicle_type_name": "Ô tô", "status": "ACTIVE", "check_in_at": "2026-12-03T15:29:00+00:00",
               "fee_amount": null, "payment": null },
  "capacity": { "capacity": 50, "occupied": 50, "available": 0 }
}
```

### 2.2. Tra cứu

| API | Dùng khi | Tham số |
|---|---|---|
| `GET /api/sessions` | Màn hình tra cứu, có phân trang | `plate`, `code`, `vehicle_type_id`, `status` (nhiều giá trị cách nhau dấu phẩy), `from`, `to`, `page`, `per_page` |
| `GET /api/sessions/lookup?q=` | Xe ra: tìm **một** lượt đang chiếm chỗ theo mã vé hoặc biển số | `q`; không thấy → `SESSION_NOT_FOUND` (404) |
| `GET /api/sessions/{id}` | Chi tiết một lượt | – |

`from`/`to` là ngày theo giờ Việt Nam, được đổi sang khoảng UTC trước khi lọc.

### 2.3. Xe ra và tính phí – `POST /api/sessions/{id}/checkout`

```json
{ "plate_number": "30A-123.45", "vehicle_type_id": 2 }
```

1. `_lock_session()` khoá dòng lượt gửi để hai người không cùng tính phí hoặc thu tiền một lượt.
2. So biển số (theo `plate_key`) và loại xe thực tế với lượt gửi. Có sai lệch:
   - Nhân viên → `VEHICLE_MISMATCH` (409), `details.mismatches` liệt kê trường sai.
   - Quản lý gửi thêm `"override": true, "override_note": "<lý do>"` → được tính phí; lý do được thêm vào
     **đầu** `note`, giữ ghi chú lúc nhận xe: `[QL xác minh] <lý do>; <ghi chú cũ>` (tối đa 255 ký tự).
3. `current_price_rule(loại xe, thời điểm ra)` → bảng giá có `effective_from` lớn nhất ≤ thời điểm ra.
   Không có → `NO_PRICE_RULE` (409).
4. Ghi `check_out_at`, `duration_minutes`, `price_rule_id`, `fee_amount`, `checked_out_by`, chuyển sang
   `PENDING_PAYMENT`.

Gọi lại `checkout` khi đang `PENDING_PAYMENT` sẽ tính lại theo thời điểm hiện tại (nút *Tính lại phí*) và
ghi người tính lại vào `checked_out_by`.

`cancel-checkout` xoá các trường trên và đưa lượt về `ACTIVE`. Chỉ người đã tính phí (`checked_out_by`) hoặc
quản lý được huỷ; người khác nhận `FORBIDDEN` (403). Giao diện ẩn nút *Huỷ / đối chiếu lại* với người không có
quyền, dựa trên trường `checked_out_by_id` của lượt gửi.

### 2.4. Thanh toán – `POST /api/sessions/{id}/pay`

```json
{ "method": "CASH", "note": "" }
```

1. Khoá lượt gửi; kiểm tra trạng thái (mục 1).
2. Phí đã tính quá `QUOTE_TTL` = 15 phút → `QUOTE_EXPIRED` (409), phải tính lại phí.
3. `method` thuộc `CASH`, `TRANSFER`.
4. Lưu `Payment` với số tiền đúng bằng `fee_amount`, chuyển lượt sang `COMPLETED` trong **cùng một commit**
   → chỗ được giải phóng ngay khi giao dịch được lưu.

### 2.5. Chuyển quản lý xác minh – `/api/incidents`

| API | Quyền | Ghi chú |
|---|---|---|
| `GET /api/incidents` | NV, QL | Nhân viên chỉ thấy yêu cầu do mình tạo |
| `POST /api/incidents` | NV, QL | `type` ∈ `LOT_FULL`, `DUPLICATE_ACTIVE`, `SESSION_NOT_FOUND`, `INFO_MISMATCH`, `OTHER`; `description` bắt buộc; lượt gửi đã có yêu cầu đang chờ xử lý → `DUPLICATE` (409) |
| `POST /api/incidents/{id}/resolve` | QL | `resolution_note` bắt buộc; yêu cầu đã xử lý → `INVALID_STATE` |

Giao diện tự điền `type` từ mã lỗi: `LOT_FULL`→`LOT_FULL`, `DUPLICATE_ACTIVE_SESSION`→`DUPLICATE_ACTIVE`,
`SESSION_NOT_FOUND`→`SESSION_NOT_FOUND`, `VEHICLE_MISMATCH`→`INFO_MISMATCH`.

---

## 3. Tính phí

```
duration_minutes = ⌈(giờ ra − giờ vào) tính bằng giây / 60⌉

PER_TURN : phí = đơn giá
PER_HOUR : phí = max(1, ⌈phút / 60⌉)   × đơn giá
PER_DAY  : phí = max(1, ⌈phút / 1440⌉) × đơn giá
```

Giá trị biên (đơn giá theo giờ 20.000 đ, theo ngày 50.000 đ):

| Thời gian gửi | Số phút | Theo giờ | Theo ngày |
|---|---|---|---|
| 30 giây | 1 | 1 giờ → 20.000 đ | 1 ngày → 50.000 đ |
| 60 phút | 60 | 1 giờ → 20.000 đ | 1 ngày → 50.000 đ |
| 60 phút 1 giây | 61 | 2 giờ → 40.000 đ | 1 ngày → 50.000 đ |
| 2 giờ 10 phút | 130 | 3 giờ → 60.000 đ | 1 ngày → 50.000 đ |
| 24 giờ 1 phút | 1.441 | 25 giờ → 500.000 đ | 2 ngày → 100.000 đ |

Bảng giá dùng để tính được lưu vào `price_rule_id` của lượt gửi. Đổi giá là tạo bản ghi `price_rules` mới,
không sửa bản cũ, nên số tiền của giao dịch đã hoàn tất không thay đổi (BR05).

---

## 4. Xử lý đồng thời

**Vượt sức chứa (BR02).** Nếu hai cổng cùng đếm rồi mới tạo lượt gửi, cả hai có thể thấy còn 1 chỗ và cùng
nhận xe. `check_in()` khoá dòng loại xe **trước** khi đếm:

```
Cổng A: khoá dòng Ô tô → đếm 49/50 → tạo lượt → commit (nhả khoá)
Cổng B: xin khoá … chờ …        → được khoá → đếm 50/50 → LOT_FULL
```

Khoá theo từng loại xe nên xe máy và ô tô vẫn nhận song song. `PUT /api/vehicle-types/{id}` dùng cùng khoá,
nên không thể giảm sức chứa đúng lúc đang nhận xe.

**Trùng biển số (BR01).** Hai request cùng biển số nhưng khác loại xe khoá hai dòng khác nhau. Lớp chặn cuối
là chỉ mục duy nhất có điều kiện trong PostgreSQL:

```sql
CREATE UNIQUE INDEX uq_parking_sessions_active_plate ON parking_sessions (plate_key)
WHERE status IN ('ACTIVE', 'PENDING_PAYMENT');
```

Request thứ hai bị `IntegrityError` khi `flush()`; code rollback và trả `DUPLICATE_ACTIVE_SESSION`.

**Yêu cầu xác minh trùng.** Mỗi lượt gửi chỉ có tối đa một yêu cầu `OPEN`. API kiểm tra trước khi tạo; hai yêu
cầu gửi cùng lúc thì chỉ mục `uq_incidents_open_session` (`UNIQUE (session_id) WHERE status = 'OPEN'`) từ chối
yêu cầu thứ hai và API trả `DUPLICATE`. Yêu cầu không gắn lượt gửi (`session_id` rỗng) không bị giới hạn.

**Thu tiền hai lần.** `checkout`, `cancel-checkout`, `pay` đều khoá dòng lượt gửi; `payments.session_id` có
ràng buộc `UNIQUE`; lượt đã `COMPLETED` trả `ALREADY_PAID`.

---

## 5. Ràng buộc dữ liệu ở CSDL

Ngoài kiểm tra trong code, bảng `parking_sessions` có các ràng buộc `CHECK` để dữ liệu sai không thể được ghi,
kể cả khi sửa trực tiếp trong CSDL:

| Ràng buộc | Điều kiện | Ý nghĩa |
|---|---|---|
| `ck_parking_sessions_status` | `status IN ('ACTIVE', 'PENDING_PAYMENT', 'COMPLETED')` | Chỉ 3 trạng thái hợp lệ |
| `ck_parking_sessions_time` | `check_out_at IS NULL OR check_out_at >= check_in_at` | Giờ ra không trước giờ vào (BR04) |
| `ck_parking_sessions_fee` | `fee_amount >= 0 AND duration_minutes >= 0` | Phí và thời lượng không âm |
| `ck_parking_sessions_checkout_data` | `(status = 'ACTIVE') = (check_out_at IS NULL AND fee_amount IS NULL)` | Đang gửi thì chưa có giờ ra, phí; đã tính phí thì phải có đủ |
| `uq_parking_sessions_active_plate` | `UNIQUE (plate_key) WHERE status IN ('ACTIVE', 'PENDING_PAYMENT')` | Mỗi biển số một lượt chiếm chỗ (BR01) |

Các ràng buộc này nằm trong migration `0001_initial_schema.py`. Database tạo trước khi có chúng cần tạo lại
(`docker compose down -v`, `docker compose up -d`, `flask db upgrade`, `flask seed`) mới được áp dụng.

---

## 6. Mã lỗi của phần vận hành

| Mã | HTTP | Khi nào |
|---|---|---|
| `INVALID_PLATE` | 400 | Biển số trống hoặc sai định dạng |
| `INVALID_VEHICLE_TYPE` | 400 | Loại xe không tồn tại hoặc ngừng tiếp nhận |
| `DUPLICATE_ACTIVE_SESSION` | 409 | Biển số đang có lượt chiếm chỗ |
| `LOT_FULL` | 409 | Hết chỗ cho loại xe |
| `SESSION_NOT_FOUND` | 404 | Không có lượt phù hợp |
| `SESSION_NOT_ACTIVE` | 409 | Tính phí cho lượt đã kết thúc |
| `VEHICLE_MISMATCH` | 409 | Biển số hoặc loại xe thực tế không khớp |
| `NO_PRICE_RULE` | 409 | Loại xe chưa có bảng giá hiệu lực lúc tính phí |
| `INVALID_STATE` | 409 | Thao tác sai trạng thái |
| `QUOTE_EXPIRED` | 409 | Phí đã tính quá 15 phút |
| `ALREADY_PAID` | 409 | Lượt đã thanh toán |
| `FORBIDDEN` | 403 | Huỷ tính phí khi không phải người đã tính phí hoặc quản lý |
| `DUPLICATE` | 409 | Lượt gửi đã có yêu cầu xác minh đang chờ xử lý |

---

## 7. Kiểm thử

```bash
cd backend
python -m pytest -q tests/test_sessions.py
```

| Test | Kiểm tra |
|---|---|
| `test_check_in_creates_session` | Tạo lượt, chuẩn hoá biển số, mã `LG…`, số chỗ còn lại |
| `test_check_in_rejects_invalid_plate` | `INVALID_PLATE` |
| `test_duplicate_active_session` | Cùng xe viết khác định dạng vẫn bị chặn |
| `test_lot_full` | `LOT_FULL` khi hết chỗ |
| `test_full_checkout_flow_releases_capacity` | Xe vào → tính phí 2 giờ 10 phút = 60.000 đ → chờ thanh toán vẫn chiếm chỗ → thu tiền → `ALREADY_PAID` → chỗ được giải phóng |
| `test_pay_requires_checkout_first` | Thu tiền trước khi tính phí → `INVALID_STATE` |
| `test_mismatch_blocks_staff_but_manager_can_override` | Nhân viên bị chặn, quản lý xác minh được |
| `test_lookup_not_found` | `SESSION_NOT_FOUND` |
| `test_cancel_checkout` | Huỷ tính phí đưa lượt về `ACTIVE` |
| `test_search_sessions` | Lọc theo biển số, trạng thái, loại xe |
| `test_incident_escalation` | Nhân viên tạo yêu cầu, chỉ quản lý được xử lý |
