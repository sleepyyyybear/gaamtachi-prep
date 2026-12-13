import 'faq_entry.dart';

/// Shipped answers. Everything marked reviewed: false is a PLACEHOLDER that a
/// clinician must write or approve (and a native Vietnamese speaker must check)
/// before it can reach a user. The app skips unreviewed entries in release.
const String _askClinicEn = 'If you are unsure, please ask your clinic.';
const String _askClinicVi =
    'Nếu bạn chưa chắc, hãy hỏi phòng khám của bạn nhé.';

const List<FaqEntry> kFaq = [
  // ---- greetings & basic info ------------------------------------------------
  FaqEntry(
    id: 'faq-greeting',
    kind: 'app',
    reviewed: true,
    questionsEn: [
      'Hi',
      'Hello',
      'Hey',
      'Good morning',
      'Good afternoon',
      'Good evening',
    ],
    questionsVi: ['Xin chào', 'Chào bạn', 'Chào', 'Hi', 'Hello'],
    keywords: ['hi', 'hello', 'hey', 'chao', 'xin'],
    answerEn:
        'Hello! I am Gaâmtachi, your daily PrEP companion. How can I help you today?',
    answerVi:
        'Xin chào! Mình là Gaâmtachi, bạn đồng hành PrEP của bạn. Hôm nay bạn cần mình hỗ trợ gì nè?',
  ),
  FaqEntry(
    id: 'faq-prep-what-is',
    kind: 'clinical',
    reviewed: true,
    questionsEn: ['What is PrEP?', 'Tell me about PrEP', 'What does PrEP do?'],
    questionsVi: [
      'PrEP là gì?',
      'Cho tôi biết về PrEP',
      'PrEP có tác dụng gì?',
      'Thuốc PrEP là gì?',
    ],
    keywords: ['prep', 'la', 'gi', 'what', 'tac', 'dung'],
    answerEn:
        'PrEP (Pre-Exposure Prophylaxis) is a medicine taken to prevent HIV before potential exposure. When taken as prescribed, it is highly effective at reducing HIV transmission risk.',
    answerVi:
        'PrEP (Dự phòng trước phơi nhiễm) là thuốc uống để phòng ngừa lây nhiễm HIV trước khi có nguy cơ phơi nhiễm. Khi uống đều đặn và đúng hướng dẫn, PrEP có hiệu quả bảo vệ lên đến hơn 99%.',
  ),
  FaqEntry(
    id: 'faq-prep-how-to-take',
    kind: 'clinical',
    reviewed: true,
    questionsEn: [
      'How should I take PrEP?',
      'How do I take PrEP?',
      'How to use PrEP pills?',
    ],
    questionsVi: [
      'Nên uống PrEP ra sao?',
      'Uống PrEP như thế nào?',
      'Cách uống PrEP',
      'Uống PrEP thế nào cho đúng?',
    ],
    keywords: [
      'nen',
      'uong',
      'prep',
      'ra',
      'sao',
      'cach',
      'the',
      'nao',
      'take',
      'how',
    ],
    answerEn:
        'PrEP can be taken daily (1 pill every day at the same time), or on-demand (the 2-1-1 event-driven dosing for cisgender men having sex with men). Your clinic can guide you to the regimen that best fits your lifestyle.',
    answerVi:
        'PrEP có thể uống hàng ngày (1 viên mỗi ngày vào cùng một thời điểm) hoặc theo tình huống (công thức 2-1-1 cho nam quan hệ đồng giới). Bạn hãy trao đổi với bác sĩ hoặc phòng khám để chọn cách uống phù hợp nhất nhé.',
  ),

  // ---- clinical --------------------------------------------------------------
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
    answerEn:
        'A daily pill taken a few hours late still counts. Log it when you take it. '
        'Not sure about a longer delay? Ask your clinic.',
    answerVi:
        'Uống thuốc trễ vài giờ vẫn được tính. Hãy ghi lại khi bạn uống. '
        'Trễ lâu hơn thì bạn chưa chắc? Hãy hỏi phòng khám nhé.',
  ),
  FaqEntry(
    id: 'faq-vomit',
    kind: 'clinical',
    reviewed: true,
    questionsEn: [
      'What if I throw up after taking my pill?',
      'I vomited after my dose',
    ],
    questionsVi: [
      'Tôi bị nôn sau khi uống thuốc thì sao?',
      'Uống thuốc xong tôi ói',
    ],
    keywords: ['vomit', 'throw', 'sick', 'nausea', 'non', 'oi', 'buon', 'nong'],
    answerEn:
        'Thanks for telling me. If you threw up within 1 hour of taking your pill, take another pill once your stomach settles. If it has been more than 1 hour, your body has likely absorbed the dose and you do not need to take another one. $_askClinicEn',
    answerVi:
        'Cảm ơn bạn đã nói với mình. Nếu bạn bị nôn trong vòng 1 giờ sau khi uống thuốc, hãy uống lại 1 viên khác khi bụng đỡ khó chịu. Nếu đã qua hơn 1 giờ thì cơ thể thường đã hấp thu thuốc và bạn không cần uống bù. $_askClinicVi',
  ),
  FaqEntry(
    id: 'faq-missed-days',
    kind: 'clinical',
    reviewed: true,
    questionsEn: [
      'I missed a few days of my pills',
      'What if I miss several doses?',
      'I stopped for a week, what now?',
    ],
    questionsVi: ['Tôi bỏ lỡ vài ngày thuốc', 'Quên nhiều liều thì sao?'],
    keywords: [
      'missed',
      'miss',
      'days',
      'week',
      'several',
      'few',
      'couple',
      'two',
      'three',
      'four',
      'five',
      'nhieu',
    ],
    answerEn:
        'If you missed several days, restart taking 1 pill daily as soon as you remember. Use condoms until protection is restored (usually 7 days of daily pills). $_askClinicEn',
    answerVi:
        'Nếu bạn đã bỏ lỡ nhiều ngày, hãy uống lại 1 viên mỗi ngày ngay khi nhớ ra. Hãy sử dụng bao cao su cho đến khi thuốc đạt lại hiệu quả bảo vệ (thường là 7 ngày uống đều đặn). $_askClinicVi',
  ),
  FaqEntry(
    id: 'faq-alcohol',
    kind: 'clinical',
    reviewed: true,
    questionsEn: [
      'Can I drink alcohol while on my pills?',
      'Is it ok to take it with alcohol?',
    ],
    questionsVi: [
      'Uống rượu bia khi dùng thuốc được không?',
      'Tôi có thể uống bia không?',
    ],
    keywords: ['alcohol', 'drink', 'beer', 'wine', 'ruou', 'bia'],
    answerEn:
        'Drinking alcohol does not stop PrEP from working. However, drinking heavily might cause you to forget your pill, so try to take it on your normal schedule. $_askClinicEn',
    answerVi:
        'Rượu bia không làm giảm tác dụng bảo vệ của PrEP. Tuy nhiên, uống nhiều có thể khiến bạn quên cữ thuốc, vì vậy hãy cố gắng uống đúng lịch nhé. $_askClinicVi',
  ),
  FaqEntry(
    id: 'faq-other-meds',
    kind: 'clinical',
    reviewed: true,
    questionsEn: [
      'Can I take it with other medicines?',
      'Does it mix with my other medication or supplements?',
    ],
    questionsVi: [
      'Dùng chung với thuốc khác được không?',
      'Tôi uống thêm vitamin thì sao?',
    ],
    keywords: [
      'medicine',
      'medication',
      'supplement',
      'vitamin',
      'antibiotic',
      'thuoc',
      'khac',
    ],
    answerEn:
        'PrEP has very few drug interactions and is safe with most antibiotics, pain relievers, birth control, and gender-affirming hormone therapy. A pharmacist or your clinic can check your list.',
    answerVi:
        'PrEP rất ít tương tác thuốc và an toàn với hầu hết kháng sinh, thuốc giảm đau, thuốc tránh thai và liệu pháp hormone khẳng định giới. Dược sĩ hoặc phòng khám có thể kiểm tra danh sách thuốc của bạn.',
  ),
  FaqEntry(
    id: 'faq-side-effects',
    kind: 'clinical',
    reviewed: true,
    questionsEn: [
      'Are there side effects?',
      'I feel strange after starting, is that normal?',
    ],
    questionsVi: [
      'Thuốc có tác dụng phụ không?',
      'Mới uống thuốc tôi thấy lạ, có bình thường không?',
    ],
    keywords: [
      'side',
      'effects',
      'normal',
      'stomach',
      'headache',
      'tac',
      'dung',
      'phu',
    ],
    answerEn:
        'Mild side effects like upset stomach, headache, or tiredness can happen in the first couple of weeks and usually go away on their own. Anything severe, or that worries you, deserves a call to your clinic.',
    answerVi:
        'Tác dụng phụ nhẹ như đầy bụng, đau đầu nhẹ hoặc mệt mỏi có thể xuất hiện trong 1 đến 2 tuần đầu và thường tự hết. Nếu có gì nặng hoặc làm bạn lo, hãy gọi phòng khám.',
  ),
  FaqEntry(
    id: 'faq-travel',
    kind: 'clinical',
    reviewed: true,
    questionsEn: [
      'Can I travel with my pills?',
      'What about time zones when I travel?',
    ],
    questionsVi: [
      'Đi du lịch mang theo thuốc được không?',
      'Đổi múi giờ thì uống thuốc lúc nào?',
    ],
    keywords: [
      'travel',
      'trip',
      'flight',
      'timezone',
      'abroad',
      'du',
      'lich',
      'bay',
    ],
    answerEn:
        'Yes, you can travel with your pills. Keep them in your carry-on luggage. When crossing time zones, keep your dose intervals roughly 24 hours apart and adjust to local time. $_askClinicEn',
    answerVi:
        'Được, bạn có thể mang theo thuốc khi đi du lịch. Hãy để thuốc trong hành lý xách tay. Khi đổi múi giờ, hãy giữ khoảng cách giữa các lần uống khoảng 24 giờ và điều chỉnh dần theo giờ địa phương. $_askClinicVi',
  ),
  FaqEntry(
    id: 'faq-stop',
    kind: 'clinical',
    reviewed: true,
    questionsEn: ['Can I stop taking my pills?', 'How do I stop safely?'],
    questionsVi: [
      'Tôi có thể ngừng thuốc không?',
      'Ngừng thuốc thế nào cho an toàn?',
    ],
    keywords: ['stop', 'quit', 'ngung', 'bo'],
    answerEn:
        'You can stop taking PrEP safely, but continue taking pills for 2 days after your last sex encounter if you are on daily PrEP. A clinic can help you stop in the right way.',
    answerVi:
        'Bạn có thể ngừng PrEP an toàn, nhưng hãy tiếp tục uống thêm 2 ngày sau lần quan hệ tình dục cuối cùng nếu bạn đang dùng PrEP hàng ngày. Phòng khám có thể giúp bạn ngừng đúng cách.',
  ),
  FaqEntry(
    id: 'faq-protection-start',
    kind: 'clinical',
    reviewed: true,
    questionsEn: [
      'How long until I am protected?',
      'When does it start working?',
    ],
    questionsVi: [
      'Bao lâu thì thuốc có tác dụng bảo vệ?',
      'Khi nào thuốc bắt đầu có hiệu quả?',
    ],
    keywords: [
      'protected',
      'protection',
      'working',
      'start',
      'works',
      'hieu',
      'qua',
      'bao',
      've',
    ],
    answerEn:
        'For daily PrEP, protection starts after about 7 days of daily pills for receptive anal sex, and about 21 days for receptive vaginal sex. For 2-1-1 on-demand PrEP, take 2 pills 2 to 24 hours before sex. $_askClinicEn',
    answerVi:
        'Với PrEP hàng ngày, thuốc bắt đầu bảo vệ sau khoảng 7 ngày uống đều đặn đối với quan hệ qua đường hậu môn, và khoảng 21 ngày với đường âm đạo. Với phác đồ 2-1-1, bạn uống 2 viên trước khi quan hệ 2 đến 24 giờ. $_askClinicVi',
  ),
  FaqEntry(
    id: 'faq-hiv-test',
    kind: 'clinical',
    reviewed: true,
    questionsEn: [
      'How often do I need a test?',
      'Why do I need regular check-ups?',
    ],
    questionsVi: [
      'Bao lâu tôi cần xét nghiệm một lần?',
      'Vì sao cần khám định kỳ?',
    ],
    keywords: [
      'test',
      'testing',
      'checkup',
      'clinic',
      'xet',
      'nghiem',
      'kham',
      'dinh',
      'ky',
    ],
    answerEn:
        'You need an HIV test and kidney health check about every 3 months while taking PrEP. Your clinic sets the schedule for you.',
    answerVi:
        'Bạn cần xét nghiệm HIV và kiểm tra chức năng thận định kỳ khoảng mỗi 3 tháng khi dùng PrEP. Phòng khám sẽ đặt lịch cho bạn.',
  ),
  // Drafts from backend-go/corpus-markdown/prep-who-can-use.md.
  FaqEntry(
    id: 'faq-prep-eligibility',
    kind: 'clinical',
    reviewed: false,
    questionsEn: [
      'Who might be eligible for PrEP?',
      'How do I know if PrEP is right for me?',
      'Can I start PrEP if I may be at risk for HIV?',
    ],
    questionsVi: [
      'Ai có thể dùng PrEP?',
      'Làm sao biết PrEP có phù hợp với tôi không?',
      'Tôi có nguy cơ nhiễm HIV thì có thể dùng PrEP không?',
    ],
    keywords: [
      'eligible',
      'eligibility',
      'suitable',
      'candidate',
      'risk',
      'screening',
      'dieu kien',
      'phu hop',
      'nguy co',
    ],
    answerEn:
        'PrEP may be an option for someone who is HIV-negative and may be exposed to HIV. A clinic should test for HIV, discuss your situation, and help decide whether PrEP is suitable; do not start it without an assessment.',
    answerVi:
        'PrEP có thể là một lựa chọn cho người chưa nhiễm HIV và có thể có nguy cơ phơi nhiễm HIV. Cơ sở y tế cần xét nghiệm HIV, trao đổi về tình hình của bạn và giúp đánh giá PrEP có phù hợp không; đừng tự bắt đầu dùng thuốc khi chưa được đánh giá.',
  ),
  // Draft from backend-go/corpus-markdown/prep-on-demand-2-1-1.md.
  FaqEntry(
    id: 'faq-prep-211',
    kind: 'clinical',
    reviewed: false,
    questionsEn: [
      'How does the 2-1-1 PrEP schedule work?',
      'What is event-driven PrEP?',
      'Who can use 2-1-1 PrEP?',
    ],
    questionsVi: [
      'Phác đồ PrEP 2-1-1 uống thế nào?',
      'PrEP theo tình huống 2+1+1 là gì?',
      'Ai có thể dùng PrEP 2-1-1?',
    ],
    keywords: [
      '2-1-1',
      '2+1+1',
      'event',
      'driven',
      'on-demand',
      'situational',
      'schedule',
      'phac do',
      'tinh huong',
    ],
    answerEn:
        'The Vietnamese guidance summarized here describes 2-1-1 for men who have sex with men who have sex infrequently, not for everyone. Take 2 pills 2 to 24 hours before sex, then 1 pill 24 hours after the first dose and another 24 hours later. If sex continues on following days, take 1 pill daily until 2 days after the last sex. Ask your clinic whether this regimen fits you.',
    answerVi:
        'Theo hướng dẫn tại Việt Nam được tóm tắt trong tài liệu này, PrEP 2-1-1 chỉ dành cho nam quan hệ tình dục đồng giới không thường xuyên, không áp dụng cho tất cả mọi người. Uống 2 viên trước khi quan hệ từ 2 đến 24 giờ, sau đó uống 1 viên sau liều đầu 24 giờ và thêm 1 viên sau đó 24 giờ. Nếu tiếp tục quan hệ trong những ngày tiếp theo, uống 1 viên mỗi ngày đến 2 ngày sau lần quan hệ cuối cùng. Hãy hỏi phòng khám xem phác đồ này có phù hợp với bạn không.',
  ),
  // Draft from backend-go/corpus-markdown/pep-basics.md.
  FaqEntry(
    id: 'faq-pep-after-exposure',
    kind: 'clinical',
    reviewed: false,
    questionsEn: [
      'What should I do after possible HIV exposure?',
      'How soon do I need to start PEP?',
      'Could PEP help after a condom breaks?',
    ],
    questionsVi: [
      'Tôi nên làm gì sau khi có thể đã phơi nhiễm HIV?',
      'Khi nào cần bắt đầu PEP?',
      'Bao cao su bị rách thì PEP có giúp được không?',
    ],
    keywords: [
      'pep',
      'post-exposure',
      'exposure',
      'condom',
      'needle',
      'phoi nhiem',
      'bao cao su',
      'rach',
    ],
    answerEn:
        'PEP is medicine taken after a possible HIV exposure. Seek care as soon as possible—ideally within 24 hours and no later than 72 hours after exposure—so a clinician can assess and prescribe it. Do not wait.',
    answerVi:
        'PEP là thuốc dùng sau khi có thể đã phơi nhiễm HIV. Hãy đến cơ sở y tế càng sớm càng tốt—tốt nhất trong 24 giờ và không muộn hơn 72 giờ sau phơi nhiễm—để nhân viên y tế đánh giá và kê đơn. Đừng chờ.',
  ),
  // Draft from backend-go/corpus-markdown/prep-followup-and-stopping.md.
  FaqEntry(
    id: 'faq-prep-follow-up',
    kind: 'clinical',
    reviewed: false,
    questionsEn: [
      'What happens at my PrEP follow-up visits?',
      'What will the clinic check while I am taking PrEP?',
    ],
    questionsVi: [
      'Khi tái khám PrEP, tôi sẽ được kiểm tra những gì?',
      'Phòng khám sẽ kiểm tra gì khi tôi đang dùng PrEP?',
    ],
    keywords: [
      'follow-up',
      'followup',
      'visit',
      'appointment',
      'checkup',
      'monitor',
      'tái khám',
      'kiem tra',
    ],
    answerEn:
        'Follow-up may include an HIV test, screening for sexually transmitted infections, a review of side effects, and kidney checks when relevant to your PrEP medicine. Your clinic will set the schedule and tests for you.',
    answerVi:
        'Buổi tái khám có thể gồm xét nghiệm HIV, sàng lọc bệnh lây truyền qua đường tình dục, trao đổi về tác dụng phụ và kiểm tra thận nếu phù hợp với loại PrEP bạn dùng. Phòng khám sẽ sắp xếp lịch và xét nghiệm cho bạn.',
  ),
  // Draft from backend-go/corpus-markdown/who-lenacapavir-prep-2025.md.
  FaqEntry(
    id: 'faq-lenacapavir-prep',
    kind: 'clinical',
    reviewed: false,
    questionsEn: [
      'What is lenacapavir PrEP?',
      'Is there a long-acting injection for HIV prevention?',
      'Can PrEP be given as an injection?',
    ],
    questionsVi: [
      'PrEP lenacapavir là gì?',
      'Có thuốc tiêm tác dụng lâu dài để phòng HIV không?',
      'PrEP có thể dùng dạng tiêm không?',
    ],
    keywords: [
      'lenacapavir',
      'long-acting',
      'injectable',
      'injection',
      'shot',
      'tiem',
      'tac dung lau',
    ],
    answerEn:
        'WHO recommends injectable lenacapavir as an additional long-acting HIV prevention option. Whether it is approved or available locally can change, so ask a clinic about current options and do not buy injections online.',
    answerVi:
        'WHO khuyến nghị lenacapavir dạng tiêm như một lựa chọn bổ sung có tác dụng lâu dài để phòng HIV. Việc thuốc được cấp phép hoặc có sẵn tại địa phương có thể thay đổi, vì vậy hãy hỏi cơ sở y tế về các lựa chọn hiện có và đừng mua thuốc tiêm trên mạng.',
  ),

  // ---- app (from the product spec, no medical claims) ---------------------------
  FaqEntry(
    id: 'faq-streak',
    kind: 'app',
    reviewed: true,
    questionsEn: [
      'How does my streak work?',
      'What is a streak?',
      'Why did my streak reset?',
    ],
    questionsVi: [
      'Chuỗi ngày hoạt động thế nào?',
      'Vì sao chuỗi của tôi bị mất?',
    ],
    keywords: ['streak', 'freeze', 'reset', 'chuoi', 'ngay'],
    answerEn:
        'Your streak counts days in a row you took your dose on time or a little late. '
        'A longer delay can use a freeze if you have one, and a missed day starts the streak over. '
        'Your days together with Gaâmtachi never reset.',
    answerVi:
        'Chuỗi đếm số ngày liên tiếp bạn uống thuốc đúng giờ hoặc trễ một chút. '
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
    answerEn:
        'You can pause from your schedule any time. Your streak and your days together with Gaâmtachi stay safe, and Gaâmtachi waits for you.',
    answerVi:
        'Bạn có thể tạm dừng trong lịch của mình bất cứ lúc nào. Chuỗi và số ngày bên nhau với Gaâmtachi vẫn được giữ, Gaâmtachi sẽ chờ bạn.',
  ),
  FaqEntry(
    id: 'faq-pet-leaves',
    kind: 'app',
    reviewed: true,
    questionsEn: [
      'Will Gaâmtachi leave if I am away?',
      'Does the pet get sad or die?',
    ],
    questionsVi: [
      'Gaâmtachi có bỏ đi nếu tôi vắng mặt không?',
      'Thú cưng có buồn hay chết không?',
    ],
    keywords: ['leave', 'die', 'sad', 'away', 'gaamtachi', 'bong', 'bo', 'di'],
    answerEn:
        'Gaâmtachi never leaves. If you are away, Gaâmtachi just waits, and is happy when you are back.',
    answerVi:
        'Gaâmtachi không bao giờ bỏ đi. Nếu bạn vắng mặt, Gaâmtachi chỉ chờ, và rất vui khi bạn quay lại.',
  ),
  FaqEntry(
    id: 'faq-hide-reminders',
    kind: 'app',
    reviewed: true,
    questionsEn: [
      'Can I hide what the reminders say?',
      'How do I make reminders private?',
      'Change reminder wording',
    ],
    questionsVi: [
      'Tôi có thể đổi nội dung nhắc nhở không?',
      'Làm sao để lời nhắc kín đáo hơn?',
    ],
    keywords: [
      'reminder',
      'reminders',
      'private',
      'wording',
      'text',
      'message',
      'change',
      'notification',
      'hide',
      'nhac',
      'nho',
      'kin',
      'dao',
    ],
    answerEn:
        'Yes. Reminders say "Time to feed your pet" by default, and you can write your own words under Privacy and reminders.',
    answerVi:
        'Được. Lời nhắc mặc định là "Time to feed your pet", và bạn có thể tự viết nội dung trong mục Riêng tư và nhắc nhở.',
  ),
  FaqEntry(
    id: 'faq-coins',
    kind: 'app',
    reviewed: true,
    questionsEn: ['What are coins for?', 'Can I buy coins?'],
    questionsVi: ['Xu dùng để làm gì?', 'Tôi có thể mua xu không?'],
    keywords: ['coin', 'coins', 'shop', 'buy', 'money', 'xu', 'mua', 'tien'],
    answerEn:
        'Coins are just for fun, to dress up Gaâmtachi and decorate its room. You cannot buy them with money, and there are no timers.',
    answerVi:
        'Xu chỉ để vui, dùng để mặc đồ và trang trí phòng cho Gaâmtachi. Không thể mua bằng tiền, và không có giới hạn thời gian.',
  ),
  FaqEntry(
    id: 'faq-account-history',
    kind: 'app',
    reviewed: true,
    questionsEn: [
      'How does account sync work?',
      'Can I get my history on another phone?',
      'What if I lose my phone?',
    ],
    questionsVi: [
      'Đồng bộ tài khoản hoạt động thế nào?',
      'Tôi có thể xem lịch sử trên điện thoại khác không?',
      'Nếu tôi mất điện thoại thì sao?',
    ],
    keywords: [
      'sync',
      'account',
      'history',
      'phone',
      'device',
      'dong bo',
      'tai khoan',
      'lich su',
      'dien thoai',
    ],
    answerEn:
        'After you sign in, your app event history syncs with your account and can be restored on another signed-in device. '
        'The server copy is not end-to-end encrypted by the app. If account sync is unavailable, the data stays on this phone.',
    answerVi:
        'Sau khi đăng nhập, lịch sử sự kiện của ứng dụng sẽ đồng bộ với tài khoản và có thể được khôi phục trên thiết bị khác đã đăng nhập. '
        'Bản sao trên máy chủ không được ứng dụng mã hóa đầu cuối. Nếu không thể đồng bộ tài khoản, dữ liệu vẫn ở trên điện thoại này.',
  ),
  FaqEntry(
    id: 'faq-delete-data',
    kind: 'app',
    reviewed: true,
    questionsEn: ['How do I delete my data?', 'Can I erase my account?'],
    questionsVi: ['Làm sao để xóa dữ liệu của tôi?', 'Tôi muốn xóa tài khoản'],
    keywords: [
      'delete',
      'erase',
      'remove',
      'account',
      'data',
      'xoa',
      'tai',
      'khoan',
    ],
    answerEn:
        'You can delete your account and its event history from Settings. Deleting your account also erases the data on this phone.',
    answerVi:
        'Bạn có thể xóa tài khoản và lịch sử sự kiện trong Cài đặt. Xóa tài khoản cũng xóa dữ liệu trên điện thoại này.',
  ),
];
