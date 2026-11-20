import 'faq_entry.dart';

/// Shipped answers. Everything marked reviewed: false is a PLACEHOLDER that a
/// clinician must write or approve (and a native Vietnamese speaker must check)
/// before it can reach a user. The app skips unreviewed entries in release.
const String _askClinicEn = 'If you are unsure, please ask your clinic.';
const String _askClinicVi = 'Nếu bạn chưa chắc, hãy hỏi phòng khám của bạn nhé.';

const List<FaqEntry> kFaq = [
  // ---- clinical (placeholders until reviewed) ---------------------------------
  FaqEntry(
    id: 'faq-late-dose',
    kind: 'clinical',
    questionsEn: [
      'What if I am late taking my pill?',
      'I took my pill late, does it still count?',
      'I forgot my pill today',
    ],
    questionsVi: [
      'Nếu tôi uống thuốc trễ thì sao?',
      'Tôi quên uống thuốc hôm nay',
      'Uống thuốc muộn có sao không?',
    ],
    keywords: ['late', 'forgot', 'forget', 'delay', 'tre', 'muon', 'quen'],
    answerEn: 'A daily pill taken a few hours late still counts. Log it when you take it. '
        'Not sure about a longer delay? Ask your clinic.',
    answerVi: 'Uống thuốc trễ vài giờ vẫn được tính. Hãy ghi lại khi bạn uống. '
        'Trễ lâu hơn thì bạn chưa chắc? Hãy hỏi phòng khám nhé.',
  ),
  FaqEntry(
    id: 'faq-vomit',
    kind: 'clinical',
    questionsEn: [
      'What if I throw up after taking my pill?',
      'I vomited after my dose',
    ],
    questionsVi: ['Tôi bị nôn sau khi uống thuốc thì sao?', 'Uống thuốc xong tôi ói'],
    keywords: ['vomit', 'throw', 'sick', 'nausea', 'non', 'oi', 'buon', 'nong'],
    answerEn: 'Thanks for telling me. [Authored passage about vomiting after a dose, clinician-reviewed]. $_askClinicEn',
    answerVi: 'Cảm ơn bạn đã nói với mình. [Đoạn viết về việc nôn sau khi uống thuốc, đã được bác sĩ duyệt]. $_askClinicVi',
  ),
  FaqEntry(
    id: 'faq-missed-days',
    kind: 'clinical',
    questionsEn: ['I missed a few days of my pills', 'What if I miss several doses?', 'I stopped for a week, what now?'],
    questionsVi: ['Tôi bỏ lỡ vài ngày thuốc', 'Quên nhiều liều thì sao?'],
    keywords: ['missed', 'miss', 'days', 'week', 'several', 'few', 'couple', 'two', 'three', 'four', 'five', 'nhieu'],
    answerEn: '[Authored passage about missing several days, clinician-reviewed]. $_askClinicEn',
    answerVi: '[Đoạn viết về việc bỏ lỡ nhiều ngày, đã được bác sĩ duyệt]. $_askClinicVi',
  ),
  FaqEntry(
    id: 'faq-alcohol',
    kind: 'clinical',
    questionsEn: ['Can I drink alcohol while on my pills?', 'Is it ok to take it with alcohol?'],
    questionsVi: ['Uống rượu bia khi dùng thuốc được không?', 'Tôi có thể uống bia không?'],
    keywords: ['alcohol', 'drink', 'beer', 'wine', 'ruou', 'bia'],
    answerEn: '[Authored passage about alcohol, clinician-reviewed]. $_askClinicEn',
    answerVi: '[Đoạn viết về rượu bia, đã được bác sĩ duyệt]. $_askClinicVi',
  ),
  FaqEntry(
    id: 'faq-other-meds',
    kind: 'clinical',
    questionsEn: [
      'Can I take it with other medicines?',
      'Does it mix with my other medication or supplements?',
    ],
    questionsVi: ['Dùng chung với thuốc khác được không?', 'Tôi uống thêm vitamin thì sao?'],
    keywords: ['medicine', 'medication', 'supplement', 'vitamin', 'antibiotic', 'thuoc', 'khac'],
    answerEn: '[Authored passage about other medicines, clinician-reviewed]. A pharmacist or your clinic can check your list.',
    answerVi: '[Đoạn viết về các thuốc khác, đã được bác sĩ duyệt]. Dược sĩ hoặc phòng khám có thể kiểm tra danh sách thuốc của bạn.',
  ),
  FaqEntry(
    id: 'faq-side-effects',
    kind: 'clinical',
    questionsEn: ['Are there side effects?', 'I feel strange after starting, is that normal?'],
    questionsVi: ['Thuốc có tác dụng phụ không?', 'Mới uống thuốc tôi thấy lạ, có bình thường không?'],
    keywords: ['side', 'effects', 'normal', 'stomach', 'headache', 'tac', 'dung', 'phu'],
    answerEn: '[Authored passage about common early side effects, clinician-reviewed]. '
        'Anything severe, or that worries you, deserves a call to your clinic.',
    answerVi: '[Đoạn viết về tác dụng phụ thường gặp lúc đầu, đã được bác sĩ duyệt]. '
        'Nếu có gì nặng hoặc làm bạn lo, hãy gọi phòng khám.',
  ),
  FaqEntry(
    id: 'faq-travel',
    kind: 'clinical',
    questionsEn: ['Can I travel with my pills?', 'What about time zones when I travel?'],
    questionsVi: ['Đi du lịch mang theo thuốc được không?', 'Đổi múi giờ thì uống thuốc lúc nào?'],
    keywords: ['travel', 'trip', 'flight', 'timezone', 'abroad', 'du', 'lich', 'bay'],
    answerEn: '[Authored passage about travel and time zones, clinician-reviewed]. $_askClinicEn',
    answerVi: '[Đoạn viết về đi lại và múi giờ, đã được bác sĩ duyệt]. $_askClinicVi',
  ),
  FaqEntry(
    id: 'faq-stop',
    kind: 'clinical',
    questionsEn: ['Can I stop taking my pills?', 'How do I stop safely?'],
    questionsVi: ['Tôi có thể ngừng thuốc không?', 'Ngừng thuốc thế nào cho an toàn?'],
    keywords: ['stop', 'quit', 'ngung', 'bo'],
    answerEn: '[Authored passage about stopping, clinician-reviewed]. A clinic can help you stop in the right way.',
    answerVi: '[Đoạn viết về việc ngừng thuốc, đã được bác sĩ duyệt]. Phòng khám có thể giúp bạn ngừng đúng cách.',
  ),
  FaqEntry(
    id: 'faq-protection-start',
    kind: 'clinical',
    questionsEn: ['How long until I am protected?', 'When does it start working?'],
    questionsVi: ['Bao lâu thì thuốc có tác dụng bảo vệ?', 'Khi nào thuốc bắt đầu có hiệu quả?'],
    keywords: ['protected', 'protection', 'working', 'start', 'works', 'hieu', 'qua', 'bao', 've'],
    answerEn: '[Authored passage about when protection starts, clinician-reviewed]. $_askClinicEn',
    answerVi: '[Đoạn viết về thời điểm thuốc bắt đầu bảo vệ, đã được bác sĩ duyệt]. $_askClinicVi',
  ),
  FaqEntry(
    id: 'faq-hiv-test',
    kind: 'clinical',
    questionsEn: ['How often do I need a test?', 'Why do I need regular check-ups?'],
    questionsVi: ['Bao lâu tôi cần xét nghiệm một lần?', 'Vì sao cần khám định kỳ?'],
    keywords: ['test', 'testing', 'checkup', 'clinic', 'xet', 'nghiem', 'kham', 'dinh', 'ky'],
    answerEn: '[Authored passage about regular testing, clinician-reviewed]. Your clinic sets the schedule for you.',
    answerVi: '[Đoạn viết về xét nghiệm định kỳ, đã được bác sĩ duyệt]. Phòng khám sẽ đặt lịch cho bạn.',
  ),

  // ---- app (from the product spec, no medical claims) ---------------------------
  FaqEntry(
    id: 'faq-streak',
    kind: 'app',
    reviewed: true,
    questionsEn: ['How does my streak work?', 'What is a streak?', 'Why did my streak reset?'],
    questionsVi: ['Chuỗi ngày hoạt động thế nào?', 'Vì sao chuỗi của tôi bị mất?'],
    keywords: ['streak', 'freeze', 'reset', 'chuoi', 'ngay'],
    answerEn: 'Your streak counts days in a row you took your dose on time or a little late. '
        'A longer delay can use a freeze if you have one, and a missed day starts the streak over. '
        'Your days together with Gaâmtachi never reset.',
    answerVi: 'Chuỗi đếm số ngày liên tiếp bạn uống thuốc đúng giờ hoặc trễ một chút. '
        'Trễ lâu hơn có thể dùng một lượt đóng băng nếu bạn còn, và bỏ lỡ một ngày thì chuỗi bắt đầu lại. '
        'Số ngày bên nhau với Gaâmtachi không bao giờ mất.',
  ),
  FaqEntry(
    id: 'faq-pause',
    kind: 'app',
    reviewed: true,
    questionsEn: ['How do I pause?', 'Can I take a break from the app?'],
    questionsVi: ['Làm sao để tạm dừng?', 'Tôi muốn nghỉ một thời gian'],
    keywords: ['pause', 'break', 'tam', 'dung', 'nghi'],
    answerEn: 'You can pause from your schedule any time. Your streak and your days together with Gaâmtachi stay safe, and Gaâmtachi waits for you.',
    answerVi: 'Bạn có thể tạm dừng trong lịch của mình bất cứ lúc nào. Chuỗi và số ngày bên nhau với Gaâmtachi vẫn được giữ, Gaâmtachi sẽ chờ bạn.',
  ),
  FaqEntry(
    id: 'faq-pet-leaves',
    kind: 'app',
    reviewed: true,
    questionsEn: ['Will Gaâmtachi leave if I am away?', 'Does the pet get sad or die?'],
    questionsVi: ['Gaâmtachi có bỏ đi nếu tôi vắng mặt không?', 'Thú cưng có buồn hay chết không?'],
    keywords: ['leave', 'die', 'sad', 'away', 'gaamtachi', 'bong', 'bo', 'di'],
    answerEn: 'Gaâmtachi never leaves. If you are away, Gaâmtachi just waits, and is happy when you are back.',
    answerVi: 'Gaâmtachi không bao giờ bỏ đi. Nếu bạn vắng mặt, Gaâmtachi chỉ chờ, và rất vui khi bạn quay lại.',
  ),
  FaqEntry(
    id: 'faq-hide-reminders',
    kind: 'app',
    reviewed: true,
    questionsEn: ['Can I hide what the reminders say?', 'How do I make reminders private?', 'Change reminder wording'],
    questionsVi: ['Tôi có thể đổi nội dung nhắc nhở không?', 'Làm sao để lời nhắc kín đáo hơn?'],
    keywords: ['reminder', 'reminders', 'private', 'wording', 'text', 'message', 'change', 'notification', 'hide', 'nhac', 'nho', 'kin', 'dao'],
    answerEn: 'Yes. Reminders say "Time to feed your pet" by default, and you can write your own words under Privacy and reminders.',
    answerVi: 'Được. Lời nhắc mặc định là "Time to feed your pet", và bạn có thể tự viết nội dung trong mục Riêng tư và nhắc nhở.',
  ),
  FaqEntry(
    id: 'faq-coins',
    kind: 'app',
    reviewed: true,
    questionsEn: ['What are coins for?', 'Can I buy coins?'],
    questionsVi: ['Xu dùng để làm gì?', 'Tôi có thể mua xu không?'],
    keywords: ['coin', 'coins', 'shop', 'buy', 'money', 'xu', 'mua', 'tien'],
    answerEn: 'Coins are just for fun, to dress up Gaâmtachi and decorate its room. You cannot buy them with money, and there are no timers.',
    answerVi: 'Xu chỉ để vui, dùng để mặc đồ và trang trí phòng cho Gaâmtachi. Không thể mua bằng tiền, và không có giới hạn thời gian.',
  ),
  FaqEntry(
    id: 'faq-backup',
    kind: 'app',
    reviewed: true,
    questionsEn: ['How is my data backed up?', 'What if I lose my phone?', 'What if I forget my password?'],
    questionsVi: ['Dữ liệu của tôi được sao lưu thế nào?', 'Nếu tôi mất điện thoại thì sao?', 'Quên mật khẩu thì sao?'],
    keywords: ['backup', 'password', 'lose', 'lost', 'phone', 'restore', 'sao', 'luu', 'mat', 'khau'],
    answerEn: 'Your progress is saved with encryption that only your password can open, so no one else can read it. '
        'If you lose your phone, sign in on a new one and restore it. If you forget your password, nobody can restore it.',
    answerVi: 'Tiến trình của bạn được lưu bằng mã hóa mà chỉ mật khẩu của bạn mở được, nên không ai khác đọc được. '
        'Nếu mất điện thoại, hãy đăng nhập trên máy mới và khôi phục. Nếu quên mật khẩu, không ai có thể khôi phục giúp bạn.',
  ),
  FaqEntry(
    id: 'faq-delete-data',
    kind: 'app',
    reviewed: true,
    questionsEn: ['How do I delete my data?', 'Can I erase my account?'],
    questionsVi: ['Làm sao để xóa dữ liệu của tôi?', 'Tôi muốn xóa tài khoản'],
    keywords: ['delete', 'erase', 'remove', 'account', 'data', 'xoa', 'tai', 'khoan'],
    answerEn: 'You can delete your backup, or your whole account, from Settings. Deleting your account also erases the data on this phone.',
    answerVi: 'Bạn có thể xóa bản sao lưu, hoặc toàn bộ tài khoản, trong Cài đặt. Xóa tài khoản cũng xóa dữ liệu trên điện thoại này.',
  ),
];
