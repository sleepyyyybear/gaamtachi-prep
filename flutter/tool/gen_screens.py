import os, re, glob
ROOT=os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)),'..','lib'))
OUT=ROOT+'/ui'
def _esc(t): return t.replace('\\','\\\\').replace("'","\\'").replace('$','\\$').replace('\n','\\n')
def L(s):
    """A Dart string literal. Text with {{name}} becomes tr('... {name} ...', {'name': s.name}) so the
    English key stays fixed and the Vietnamese version can reorder the values."""
    names=re.findall(r'\{\{(\w+)\}\}',s)
    if not names:
        return "'"+_esc(s)+"'"
    key=re.sub(r'\{\{(\w+)\}\}',r'{\1}',s)
    args=", ".join(f"'{n}': s.{n}" for n in dict.fromkeys(names))
    return "tr('"+_esc(key)+"', {"+args+"})"
def Rt(n):
    if n is None: return 'null'
    if n=='<back>': return 'kBack'
    return 'R.'+n
STAY="kStay"
ACTS={
 'logDose':"(c) => StoreScope.of(c).logDose()",
 'skip':"(c) { StoreScope.of(c).skipDose(); return null; }",
 'hideHealth':"(c) { StoreScope.of(c).enterPetOnly(); return kStay; }",
 'introDone':"(c) { Navigator.of(c).pushNamedAndRemoveUntil(R.home, (_) => false); return kStay; }",
 'register':"(c) { StoreScope.of(c).register(); return null; }",
 'openAddPills':"(c) => StoreScope.of(c).beginAddPills()",
 'addPills':"(c) { final s = StoreScope.of(c); final err = s.addPillsError(); if (err != null) { wSnack(c, err); return kStay; } s.addPills(); wSnack(c, tr('Added. You now have {n} pills.', {'n': s.pillsLeft})); return null; }",
 'openLogTest':"(c) => StoreScope.of(c).beginLogTest()",
 'saveTest':"(c) { final s = StoreScope.of(c); final err = s.logTestError(); if (err != null) { wSnack(c, err); return kStay; } s.saveTest(); wSnack(c, s.testSavedMessage); return null; }",
 'editSchedule':"(c) => StoreScope.of(c).beginEdit()",
 'saveEditPill':"(c) { final s = StoreScope.of(c); final err = s.editPillError(); if (err != null) { wSnack(c, err); return kStay; } s.saveEdit(); wSnack(c, 'Saved'); return null; }",
 'saveEditInj':"(c) { final s = StoreScope.of(c); final err = s.editInjectionError(); if (err != null) { wSnack(c, err); return kStay; } s.saveEdit(); wSnack(c, 'Saved'); return null; }",
 'saveEditEvent':"(c) { final s = StoreScope.of(c); final err = s.editEventError(); if (err != null) { wSnack(c, err); return kStay; } s.saveEdit(); wSnack(c, 'Saved'); return null; }",
 'regimenNext':"(c) { final r = StoreScope.of(c).drafts['regimen']; return r == 'injection' ? R.setupInjection : (r == 'event' ? R.setupEventDriven : R.setupPill); }",
 'startDaily':"(c) { final s = StoreScope.of(c); final err = s.dailyError(); if (err != null) { wSnack(c, err); return kStay; } s.startDaily(); s.requestReminderPermission(); return null; }",
 'startInj':"(c) { final s = StoreScope.of(c); final err = s.injectionError(); if (err != null) { wSnack(c, err); return kStay; } s.startInjection(); s.requestReminderPermission(); return null; }",
 'startEvent':"(c) { final s = StoreScope.of(c); final err = s.eventError(); if (err != null) { wSnack(c, err); return kStay; } s.startEvent(); s.requestReminderPermission(); return null; }",
 'pause':"(c) { StoreScope.of(c).pauseSchedule(); return null; }",
 'resume':"(c) { StoreScope.of(c).resumeSchedule(); return null; }",
 'stop':"(c) { StoreScope.of(c).stopSchedule(); return null; }",
 'plan':"(c) { StoreScope.of(c).planMission(); return null; }",
 'missionTake':"(c) => StoreScope.of(c).missionTake()",
 'exposureYes':"(c) => StoreScope.of(c).logExposure(true)",
 'exposureNo':"(c) => StoreScope.of(c).logExposure(false)",
 'missionLate':"(c) { StoreScope.of(c).missionLate(); return null; }",
 'mood':"(c) { StoreScope.of(c).moodCheckIn(); return null; }",
 'saveReminderText':"(c) StoreScope.of(c).saveReminderText()",
 'callHotline':"(c) { StoreScope.of(c).callHotline(); return kStay; }",
 'buy':"(c) { final s = StoreScope.of(c); final ok = s.buySelected(); ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(ok ? 'Added to Gaâmtachi\\'s room' : 'No rush. You\\'ll get there.'))); return kStay; }",
 'gift':"(c) { StoreScope.of(c).openGift(); return kStay; }",
 'delete':"(c) => StoreScope.of(c).deleteAccount()",
 'advOff':"(c) { StoreScope.of(c).setConsent('advisor', false); return kStay; }",
 'injDone':"(c) { StoreScope.of(c).injectionDone(); return kStay; }",
 'adv5h':"(c) { StoreScope.of(c).advance(const Duration(hours: 5)); return null; }",
 'nextMorning':"(c) { StoreScope.of(c).advanceToNext(8, 30); return null; }",
 'threeDays':"(c) { StoreScope.of(c).advance(const Duration(days: 3)); return null; }",
 'reset':"(c) { StoreScope.of(c).resetDemo(); return null; }",
 'milestone':"(c) => StoreScope.of(c).demoMilestone()",
 'offline':"(c) { StoreScope.of(c).toggleOnline(false); return null; }",
 'online':"(c) { StoreScope.of(c).toggleOnline(true); return null; }",
}
def AC(a): return '' if a is None else f", act: {ACTS[a]}"

# DSL
def H(t): return f"WH({L(t)})"
def P(t): return f"WP({L(t)})"
def S(t): return f"WS({L(t)})"
def PET(label='Gaâmtachi',size=140):
    t=label.lower()
    mood='WPetMood.calm'
    if any(k in t for k in ('smiling','happy','celebrat','glad','waving','ready','growing','gift','curious')): mood='WPetMood.happy'
    if any(k in t for k in ('waiting','bag','resting')): mood='WPetMood.waiting'
    return f"WPet(label: {L(label)}, size: {size}, mood: {mood})"
def BUB(t): return f"WBubble({L(t)})"
def CARD(*c,tone=None):
    t=f", tone: {L(tone)}" if tone else ''
    return "WCard(children: ["+", ".join(c)+f"]{t})"
def NOTE(t,tone='info'): return f"WNote({L(t)}, tone: {L(tone)})"
def STATS(*s): return "WStats(["+", ".join(f"WStat({L(a)}, {L(b)}, {L(c)})" for a,b,c in s)+"])"
def BTN(l,to=None,primary=False,act=None):
    p=', primary: true' if primary else ''
    return f"WBtn({L(l)}, to: {Rt(to)}{p}{AC(act)})"
def LINK(l,to=None,act=None): return f"WLink({L(l)}, to: {Rt(to)}{AC(act)})"
def PROTO(l,to=None,act=None): return f"WProto({L('Prototype: '+l)}, to: {Rt(to)}{AC(act)})"
def COIN(t,to=None,act=None): return f"WCoin({L(t)}, to: {Rt(to)}{AC(act)})"
def CHIPS(labels,sel=0,draft=None):
    d=f", draft: {L(draft)}" if draft else ''
    return "WChips(["+", ".join(L(x) for x in labels)+f"], selected: {sel}{d})"
def TABS(labels,idx=0,routes=()):
    r="["+", ".join(Rt(x) for x in routes)+"]"
    return "WTabs(["+", ".join(L(x) for x in labels)+f"], index: {idx}, routes: {r})"
def FIELD(l,hint='',obscure=False,lines=1,enabled=True,draft=None,numeric=False):
    e='' if enabled else ', enabled: false'
    if numeric: e+=', numeric: true'
    if draft: e+=f", draft: {L(draft)}"
    return f"WField({L(l)}, hint: {L(hint)}, obscure: {str(obscure).lower()}, lines: {lines}{e})"
def SW(l,on=False,sub=None,key=None,draft=None):
    s=f", sub: {L(sub)}" if sub else ''
    if key: s+=f", setting: {L(key)}"
    if draft: s+=f", draft: {L(draft)}"
    return f"WSwitch({L(l)}, on: {str(on).lower()}{s})"
def CHECK(l,on=False,draft=None):
    d=f", draft: {L(draft)}" if draft else ''
    return f"WCheck({L(l)}, on: {str(on).lower()}{d})"
def TIMEF(l,draft,initial='20:00'): return f"WTimeField({L(l)}, draft: {L(draft)}, initial: {L(initial)})"
def DATEF(l,draft,future=False): return f"WDateField({L(l)}, draft: {L(draft)}, future: {str(future).lower()})"
def RADIO(l,sel=False,sub=None,group=None,value=None):
    s=f", sub: {L(sub)}" if sub else ''
    if group: s+=f", group: {L(group)}, value: {L(value)}"
    return f"WRadio({L(l)}, selected: {str(sel).lower()}{s})"
def ROW(t,sub=None,trail=None,to=None,act=None):
    a=AC(act)
    if sub: a+=f", sub: {L(sub)}"
    if trail: a+=f", trail: {L(trail)}"
    if to: a+=f", to: R.{to}"
    return f"WRow({L(t)}{a})"
def BAR(l,v,trail=''): return f"WBar({L(l)}, {v}, trail: {L(trail)})"
def STEPS(*s): return "WSteps(["+", ".join(f"WStep({L(a)}, {L(b)}, {L(c)})" for a,b,c in s)+"])"
def CHAT(*m): return "WChat(["+", ".join(f"WMsg({L(a)}, {L(b)})" for a,b in m)+"])"
def INPUT(hint='Type here',mic=True,enabled=True,channel='pet'):
    return f"WInputBar({L(hint)}, mic: {str(mic).lower()}, enabled: {str(enabled).lower()}, channel: {L(channel)})"
def CHATLIVE(ch): return f"WChatLive({L(ch)})"
def MSTEPS(): return "WMissionSteps()"
def LISTEN(): return "WListening()"
def GRID(items,cols=3): return "WGrid(["+", ".join(f"WItem({L(a)}, {L(b)})" for a,b in items)+f"], columns: {cols})"
def CLINICS(): return "WClinicList()"
def HELPCARD(): return "WHelpCard()"
def MYDATA(): return "WMyData()"
def LEARNCARD(): return "WLearningCard()"
def STARGAME(): return "WStarGame()"
def ADVFEEDBACK(): return "WAdvisorFeedback()"
def RECENTCOINS(): return "WRecentCoins()"
def BACKUPUI(): return "WBackup()"
def BACKUPKEY(): return "WBackupKey()"
def RESTOREUI(): return "WRestore()"
def LOGINUI(): return "WLogin()"
def ADVAGREE(): return "WAdvisorAgree()"
def ADVDELETE(): return "WAdvisorDelete()"
def CONSENTS(): return "WConsentHistory()"
def JOURNEYLIST(): return "WJourney()"
def PETTONE(): return "WPetTone()"
def SHOPGRID(): return "WShopGrid()"
def SHOPCARD(): return "WShopCard()"
def COMPANIONUI(first=False): return f"WCompanionPicker(firstRun: {str(first).lower()})"
def LOGOUT(): return "WLogOut()"
def PINSET(): return "WPinSettings()"
def LANGPICK(): return "WLanguagePicker()"
def GAP(h=12): return f"WGap({h})"

SCREENS=[]
def scr(group,name,title,body,nav=None,back=True,dark=False,help=False,bottom=(),note=''):
    SCREENS.append(dict(group=group,name=name,title=title,body=body,nav=nav,back=back,dark=dark,help=help,bottom=list(bottom),note=note))

BONG_TABS=lambda i: TABS(['Room','Chat','Shop','Rewards'],i,['petRoom','ask','shop','rewards'])
CHAT_TABS=lambda i: TABS(['Gaâmtachi','AI Advisor'],i,['ask','advisorChat'])

# ---------- onboarding_setup
G='onboarding_setup'
scr(G,'Main','Welcome',[PET('Gaâmtachi says hi'),H('Welcome'),P('Meet Gaâmtachi, your pet companion.'),LOGINUI()],back=False)
scr(G,'Companion','Choose your companion',[H('Choose your companion'),P('Gaâmtachi will be with you every day. Pick a puppy or a kitten, and give it a name.'),COMPANIONUI(True)],back=False,note='First run: species and name')
scr(G,'Restore','Restore my progress',[PET('Gaâmtachi is glad you are back'),H('Welcome back'),RESTOREUI(),LINK('Back','<back>')],back=True,note='New screen (not in the mockup)')
scr(G,'Intro1','How it works: 1 of 3',[PET('Gaâmtachi waving'),H('What stays on your phone'),P('Your doses, tests and notes are saved on this phone, encrypted. Only dates and counts are kept. Test results are never asked for.'),BTN('Next','intro2',True),LINK('Skip',None,act='introDone')],back=False)
scr(G,'Intro2','How it works: 2 of 3',[PET('Gaâmtachi listening'),H('Nothing is sent without asking'),P('A backup is optional, and it is locked with a key only you hold. The AI Advisor stays off until you agree, and you can change your mind any time in Settings.'),BTN('Next','intro3',True),LINK('Skip',None,act='introDone')])
scr(G,'Intro3','How it works: 3 of 3',[PET('Gaâmtachi at home'),H('Private when you need it'),P('Reminders use neutral words. When you leave the app, its screen is hidden. The Help button is always there if something feels urgent.'),BTN('Start with Gaâmtachi',None,True,act='introDone'),LINK('Back','<back>')])
scr(G,'HomeNew','Home: first day',[BUB('Hi, I\'m Gaâmtachi.'),PET('Gaâmtachi waving'),CARD(H('No schedule yet'),P('Set up when you\'re ready. Gaâmtachi is here either way.'),BTN('Set up my PrEP','setupRegimen',True),BTN('Not now, just say hi','petRoom'))],nav=0,help=True)
scr(G,'SetupRegimen','Set up: what you take',[H('What do you take?'),NOTE('A clinic can help you choose. The app can\'t choose for you.'),
 RADIO('A pill every day',True,'Daily PrEP',group='regimen',value='daily'),RADIO('Pills around sex (2-1-1)',False,'Event-driven',group='regimen',value='event'),RADIO('An injection at a clinic',False,'Every few months',group='regimen',value='injection'),
 BTN('Continue',None,True,act='regimenNext'),PROTO('injection path','setupInjection'),PROTO('2-1-1 path','setupEventDriven')])
scr(G,'SetupPill','Set up: your pill',[H('Your pill'),FIELD('Nickname (optional)','e.g. "my blue one"',draft='nickname'),S('Colour (optional)'),CHIPS(['White','Blue','Pink','Other'],-1,draft='color'),S('Shape (optional)'),CHIPS(['Round','Oval','Capsule'],-1,draft='shape'),
 TIMEF('Time to take it','time'),FIELD('Pills in the bottle','30',draft='pills',numeric=True),NOTE('Reminders say "Time to feed your pet". You can change the words in Privacy and reminders. When you save, your phone will ask to allow notifications.'),BTN('Save and start','home',True,act='startDaily')])
scr(G,'SetupInjection','Set up: your injection',[H('Your injection'),DATEF('Last injection date','lastInj'),DATEF('Next visit','nextInj',future=True),SW('Remind me before the visit',True,draft='remindVisit'),NOTE('The injection itself happens at a clinic. When you save, your phone will ask to allow notifications.'),BTN('Save and start','home',True,act='startInj')])
scr(G,'SetupEventDriven','Set up: 2-1-1',[H('Pills around sex'),CHECK('I confirm I am a man who has sex with men',draft='confirmMsm'),NOTE('2-1-1 is only for men who have sex with men. Wording for clinician review.','review'),
 FIELD('Pills on hand','12',draft='pills',numeric=True),SW('Remind me to test for HIV about every 3 months',True,draft='testReminder'),NOTE('There is no daily time. You plan each time. When you save, your phone will ask to allow notifications.'),BTN('Save','home',True,act='startEvent')])

# ---------- home_states
G='home_states'
HOMECOIN=COIN('{{coins}} coins · Visit Gaâmtachi\'s room','petRoom')
scr(G,'Home','Home: dose due',[BUB('Shall we do tonight\'s dose together?'),PET('Gaâmtachi smiling'),HOMECOIN,
 CARD(S('Tonight\'s dose · {{doseStatus}}'),H('{{doseTime}}'),S('On time until about 2 hours after'),BTN('I took it','taken',True,act='logDose'),BTN('I skipped','skip')),
 LINK('My PrEP: edit, pause or stop','myPrEP'),STATS(('{{streak}} days','Streak','{{freezes}} freezes left'),('{{together}} days','Together','Never resets'),('{{supplyValue}}','Supply left','{{supplyNote}}')),LINK('I picked up more pills',None,act='openAddPills'),
 LINK('Hide the health screens',None,act='hideHealth'),PROTO('5 hours later','home',act='adv5h'),PROTO('start the demo over','home',act='reset')],nav=0,help=True)
scr(G,'Waiting','Late dose: the pet waits',[BUB('I\'m waiting. No rush.'),PET('Gaâmtachi with a small bag'),HOMECOIN,
 CARD(S('Tonight\'s dose'),P('A few hours late still counts. Log it when you take it.'),BTN('I took it','takenLate',True,act='logDose'),BTN('Tell Gaâmtachi why I skipped','skip')),
 STATS(('{{streak}} days','Streak','A freeze can protect it'),('{{together}} days','Together','Never resets')),LINK('I picked up more pills',None,act='openAddPills'),PROTO('next morning','home',act='nextMorning')],nav=0,help=True)
scr(G,'HomeMissed','Home: a day missed',[BUB('I waited for you. I\'m not upset.'),PET('Gaâmtachi waiting calmly'),
 CARD(H('Yesterday\'s 8:00 pm dose wasn\'t logged'),P('What happened?'),BTN('I took it, log it now','takenLate',True,act='logDose'),BTN('I skipped it','skip'),LINK('I\'m not sure what to do','help'),tone='warn'),
 NOTE('Your streak starts again from here. Your days together never reset, and nothing you\'ve earned was taken away.','good'),
 STATS(('{{streak}} days','Streak','A fresh start'),('{{together}} days','Together','Never resets')),PROTO('3 days later','home',act='threeDays')],nav=0,help=True)
scr(G,'HomeAway','Home: several days away',[BUB('I\'ve missed you.'),PET('Gaâmtachi waiting'),
 CARD(H('It\'s been a few days'),P('How are things?'),BTN('I\'m back','home',True,act='resume'),BTN('I stopped or want a break','pauseConfirm'),BTN('I need advice','help')),
 NOTE('A clinic can tell you what to do next. The app can\'t guess. [Wording for clinician review]','review'),S('Threshold is a starting value: about 3 days.')],nav=0,help=True)
scr(G,'HomePaused','Home: schedule paused',[BUB('Take your time. I\'m here.'),PET('Gaâmtachi resting'),
 CARD(H('Paused since {{pausedSince}}'),P('No reminders. Your streak waits and nothing is lost.'),BTN('Start again','resumeConfirm',True),BTN('See details','myPrEPPaused')),HOMECOIN],nav=0,help=True)
scr(G,'HomeInjection','Home: injection',[BUB('Next visit is coming up.'),PET('Gaâmtachi smiling'),
 CARD(S('Next injection'),H('{{nextInjection}}'),P('Your clinic gives the injection.'),BTN('I got my injection',None,True,act='injDone'),BTN('Change the date','setupInjection'),BTN('Find a clinic','clinicList')),
 STATS(('3','Visits done','So far'),('{{together}} days','Together','Never resets')),HOMECOIN],nav=0,help=True)
scr(G,'HomeEvent','Home: 2-1-1',[BUB('Ready when you are.'),PET('Gaâmtachi ready'),
 CARD(H('No plan right now'),P('{{pillsLeft}} pills left · next HIV test: {{nextTestReminderText}}'),BTN('I\'m planning sex: start 2-1-1','planStart',True),BTN('Log an exposure','logExposure')),
 LINK('I picked up more pills',None,act='openAddPills'),LINK('I had an HIV test',None,act='openLogTest'),LINK('Open my mission','mission'),HOMECOIN],nav=0,help=True)

# ---------- dose_flow
G='dose_flow'
REWARD_CARD=lambda main,sub,coins: CARD(S('Coins found'),H(coins),P(main),S(sub),tone='warn')
scr(G,'Taken','Dose logged',[PET('Gaâmtachi very happy'),H('Right on time!'),CARD(S('Coins found'),ROW('{{rewardLabel}}',trail='+{{rewardCoins}}'),ROW('Mood check-in if you do it',trail='+2'),ROW('New total',trail='{{coins}}'),tone='warn'),
 STATS(('{{streak}} days','Streak','Growing'),('{{together}} days','Together','Never resets')),BTN('Mood check-in','checkin',True),BTN('Back to Gaâmtachi\'s room','petRoom'),LINK('Home','home'),PROTO('a milestone day','milestone',act='milestone')],nav=0)
scr(G,'TakenLate','Dose logged, a bit late',[PET('Gaâmtachi glad you\'re here'),H('Thank you for telling me'),CARD(ROW('Fewer coins for a late log',trail='+{{rewardCoins}}'),S('Days together never reset. Gaâmtachi never leaves.'),tone='warn'),BTN('Home','home',True),LINK('Gaâmtachi\'s room','petRoom')],nav=0)
scr(G,'Skip','Honest skip',[PET('Gaâmtachi listening'),H('Thanks for being honest'),P('Why was it skipped?'),CHIPS(['Forgot','Side effects','Ran out','Felt unwell','Other'],0),
 NOTE('Telling Gaâmtachi never costs more than staying quiet. You earn a few coins.','good'),COIN('A few coins for being honest'),BTN('Done','home',True,act='skip'),LINK('I need advice','help')],nav=0)
scr(G,'Checkin','Mood check-in',[BUB('How are you today?'),PET('Gaâmtachi listening',120),TABS(['Rough','Low','Okay','Good','Great'],1),BUB('That sounds like a heavy day, and I\'m glad you stopped by.'),
 FIELD('Want to tell me more? (optional)','Type here',lines=3),S('Only your mood is saved. Words you type are thrown away once I\'ve understood them.'),BTN('Done, +2 coins','home',True,act='mood')],nav=2)

# ---------- schedule
G='schedule'
scr(G,'MyPrEP','My PrEP',[CARD(S('Your schedule'),H('{{scheduleTitle}}'),P('{{scheduleDetail}}')),BTN('Edit',None,False,act='editSchedule'),BTN('Pause','pauseConfirm'),BTN('Stop','stopConfirm'),LINK('I had an HIV test',None,act='openLogTest'),LINK('Change what I take','setupRegimen')])
scr(G,'EditPill','Edit your pill',[H('Edit your pill'),FIELD('Nickname (optional)','e.g. "my blue one"',draft='nickname'),S('Colour (optional)'),CHIPS(['White','Blue','Pink','Other'],-1,draft='color'),S('Shape (optional)'),CHIPS(['Round','Oval','Capsule'],-1,draft='shape'),
 TIMEF('Time to take it','time'),FIELD('Pills in the bottle','30',draft='pills',numeric=True),NOTE('A new time starts from your next dose. Earlier doses are not counted late.'),BTN('Save','<back>',True,act='saveEditPill'),LINK('Cancel','<back>')])
scr(G,'EditInjection','Edit your injection',[H('Edit your injection'),DATEF('Next visit','nextInj',future=True),SW('Remind me before the visit',True,draft='remindVisit'),NOTE('The injection itself happens at a clinic.'),BTN('Save','<back>',True,act='saveEditInj'),LINK('Cancel','<back>')])
scr(G,'AddPills','I picked up more pills',[PET('Gaâmtachi with a bag',100),H('Picked up more pills?'),P('You have {{pillsLeft}} pills now. How many did you get?'),FIELD('Pills picked up','30',draft='addPills',numeric=True),NOTE('This adds to what you have. To correct the total, use Edit in My PrEP.'),BTN('Add them','<back>',True,act='addPills'),LINK('Cancel','<back>')])
scr(G,'LogTest','I had an HIV test',[PET('Gaâmtachi with you',100),H('Log an HIV test'),P('Testing regularly is part of looking after yourself. Last test logged: {{lastTestText}}.'),DATEF('Date of the test','testDate'),SW('Remind me to test again in about 3 months',True,draft='testReminder'),NOTE('Gaâmtachi does not ask for your result and does not keep it. If you have questions about a result, a clinic can help.'),BTN('Save','<back>',True,act='saveTest'),LINK('Find a clinic','clinicList'),LINK('Cancel','<back>'),S('Wording is a draft for clinician review.')])
scr(G,'EditEvent','Edit 2-1-1',[H('Edit 2-1-1'),FIELD('Pills on hand','12',draft='pills',numeric=True),SW('Remind me to test for HIV about every 3 months',True,draft='testReminder'),BTN('Save','<back>',True,act='saveEditEvent'),LINK('Cancel','<back>')])
scr(G,'PauseConfirm','Pause your schedule',[PET('Gaâmtachi resting'),H('Pause your schedule?'),P('Reminders stop. Your streak waits and nothing you\'ve earned is lost. I\'ll check in gently after a while.'),
 NOTE('Pausing because of side effects? A clinic can help.','warn'),BTN('Yes, pause','home',True,act='pause'),BTN('Keep my schedule','myPrEP'),LINK('Find a clinic','clinicList')])
scr(G,'MyPrEPPaused','My PrEP: paused',[CARD(S('Status'),H('Paused since {{pausedSince}}'),P('Streak waiting. Days together keep counting.')),BTN('Start again','resumeConfirm',True),BTN('Edit my schedule',None,False,act='editSchedule'),LINK('I had an HIV test',None,act='openLogTest'),LINK('Stop for good','stopConfirm')])
scr(G,'StopConfirm','Stop your schedule',[H('Stop your schedule?'),NOTE('Stopping PrEP is a medical decision. Please talk to a clinic first. [Wording for clinician review]','review'),
 BTN('Find a clinic','clinicList'),P('Your history and days together stay. You can set up a new schedule any time.'),BTN('Stop my schedule','home',True,act='stop'),LINK('Keep my schedule','myPrEP')])
scr(G,'ResumeConfirm','Start again',[PET('Gaâmtachi happy'),H('Welcome back'),P('Your streak and your days together are still here.'),
 NOTE('After a break a clinic may want to check something first. The app can\'t decide that. [Wording for clinician review]','review'),
 BTN('Start tonight','home',True,act='resume'),BTN('Check with my clinic first','clinicList'),BTN('Change the time first',None,False,act='editSchedule')])

# ---------- mission
G='mission'
scr(G,'PlanStart','Start 2-1-1',[H('When is it?'),RADIO('Tonight',True),RADIO('Tomorrow'),RADIO('Later this week'),
 CARD(S('Your doses'),ROW('2 pills','2 to 24 hours before'),ROW('1 pill','24 hours after the first two'),ROW('1 pill','48 hours after the first two')),
 NOTE('Reminders use neutral wording. [Wording for clinician review]','review'),BTN('Start my plan','mission',True,act='plan')])
scr(G,'Mission','2-1-1 mission',[PET('Gaâmtachi with you',90),H('Your 2-1-1 mission'),MSTEPS(),
 BTN('I took it',None,True,act='missionTake')],dark=True,help=True,
 bottom=[BTN('Another exposure? Log it','logExposure'),BTN('Something off plan? Get advice','help'),PROTO('this step is late','missionLate'),S('If you miss a step, I won\'t guess. I\'ll point you to a clinic.')])
scr(G,'LogExposure','Log an exposure',[H('Log an exposure'),FIELD('When did it happen?','Today, [TIME]'),P('Did you take 2 pills, 2 to 24 hours before?'),BTN('Yes','mission',True,act='exposureYes'),BTN('No','help',act='exposureNo'),BTN('I\'m not sure','help',act='exposureNo'),
 NOTE('Open item: this screen must also catch a pre-dose under 2 hours before and an exposure logged before any pre-dose.','warn'),NOTE('Wording for clinician review.','review')])
scr(G,'MissionLate','2-1-1: step is late',[PET('Gaâmtachi with you',100),H('This step is late'),P('Thanks for telling me. What happened?'),BTN('I took it, but late','missionOffPlan',act='missionLate'),BTN('I haven\'t taken it yet','missionOffPlan',act='missionLate'),BTN('I skipped it','missionOffPlan',act='missionLate')],dark=True,help=True)
scr(G,'MissionOffPlan','2-1-1: off plan, check with a clinic',[PET('Gaâmtachi caring',100),H('Let\'s check with a clinic'),P('I can\'t tell whether you\'re still protected. Your mission is on hold, not lost.'),
 NOTE('PEP works best within 72 hours. [Wording for clinician review]','review'),BTN('Find my clinic','clinicList',True),BTN('Call the hotline {{hotlineNumber}}',None,False,act='callHotline'),LINK('Back to Home','homeEvent')],dark=True)
scr(G,'MissionComplete','2-1-1: mission complete',[PET('Gaâmtachi celebrating'),H('Mission complete!'),CARD(S('Coins found'),H('+{{rewardCoins}}'),BAR('This month\'s limit','s.missionUsed / 60','{{missionUsed}} of 60'),S('The limit exists so the app never pays for more exposure.'),tone='warn'),BTN('Back to Home','homeEvent',True),LINK('Gaâmtachi\'s room','petRoom')],nav=0)

# ---------- help_safety
G='help_safety'
scr(G,'Help','Help card',[PET('Gaâmtachi caring',100),BUB('I\'m here with you. Let\'s find the right help.'),HELPCARD(),
 SW('Check on me tomorrow',False,sub='One gentle message tomorrow morning. It does not say why.',key='checkIn'),S('This is a fixed message, not written by AI. Gaâmtachi can\'t tell what is wrong, so please check with a clinic or emergency services.')])
scr(G,'ClinicList','Clinic list',[H('Find my clinic'),CLINICS(),BTN('Call the hotline · {{hotlineNumber}}',None,True,act='callHotline'),S('Fixed list from our backend, saved on your phone. No search, no location.')])
scr(G,'PinSettings','PIN lock',[H('PIN lock'),PINSET()])

# ---------- chat
G='chat'
scr(G,'Ask','Chat: Gaâmtachi',[BONG_TABS(1),CHAT_TABS(0),CHATLIVE('pet'),
 LINK('Ask the AI Advisor','advisorConsent'),LINK('Find my clinic','clinicList'),PROTO('switch internet off','askOffline',act='offline'),PROTO('mic is listening','askListening')],nav=1,help=True,
 bottom=[INPUT('Ask Gaâmtachi…')])
scr(G,'AskListening','Chat: Gaâmtachi, listening',[BONG_TABS(1),CHAT_TABS(0),CHATLIVE('pet'),LISTEN(),S('When you stop, your words appear in the box. Nothing is sent until you press Send.')],nav=1,help=True,bottom=[INPUT('Ask Gaâmtachi…')],note='Mic state (not a separate board in the mockup)')
scr(G,'AskOffline','Chat: Gaâmtachi (offline)',[BONG_TABS(1),CHAT_TABS(0),NOTE('You\'re offline. Gaâmtachi still works.'),CHATLIVE('pet'),PROTO('back online','ask',act='online')],nav=1,help=True,bottom=[INPUT('Ask Gaâmtachi…')])
scr(G,'AdvisorConsent','Before you ask the AI Advisor',[PET('Gaâmtachi with a helper',90),H('Before you ask the AI Advisor'),
 CARD(S('What it sees'),P('Your question, with phone numbers, emails and links removed, and a short summary: your regimen and streak. Please do not type your name or where you live.')),CARD(S('What it never sees'),P('Your dose log, your journal, your name and your phone number.')),CARD(S('Signing in'),P('The Advisor needs you to sign in with Google or Apple, only to keep a fair monthly limit. It knows you by a code made from your sign-in. It never sees your name or email. Google or Apple will know you use this app.')),
 NOTE('It is an AI, not a doctor. Answers are labelled and cite guidelines.'),CHECK('I understand and I agree'),ADVAGREE(),BTN('No thanks','ask')],nav=1)
scr(G,'AdvisorChat','Chat: AI Advisor',[BONG_TABS(1),CHAT_TABS(1),NOTE('AI Advisor · not a doctor'),CHATLIVE('ai'),
 ADVFEEDBACK(),S('Questions left this month: {{advisorQuestionsLeft}}'),LINK('What the Advisor remembers','advisorMemory'),PROTO('switch internet off','advisorOffline',act='offline')],nav=1,help=True,bottom=[INPUT('Ask the Advisor…',channel='ai')])
scr(G,'AdvisorOffline','Chat: AI Advisor (offline)',[BONG_TABS(1),CHAT_TABS(1),NOTE('Needs internet','warn'),CHATLIVE('ai'),
 CARD(P('While you\'re offline:'),BTN('Ask Gaâmtachi','ask'),BTN('Find my clinic','clinicList')),PROTO('back online','advisorChat',act='online')],nav=1,help=True,bottom=[INPUT('Needs internet',enabled=False,channel='ai')])

# ---------- bong
G='bong'
scr(G,'PetRoom','Gaâmtachi\'s room',[BONG_TABS(0),COIN('{{coins}} coins','rewards'),PET('Gaâmtachi in the room',180),
 ROW('Feed','Free, as much as you like'),ROW('Play','Free'),ROW('Cuddle','Free'),
 CARD(H('Today with Gaâmtachi'),ROW('Mood check-in','+2 coins, once a day','',to='checkin'),ROW('Learning card','+2 coins, once a day','',to='learnCard'),ROW('Catch the stars','Just for fun, no coins','',to='miniGame')),
 BTN('Dress up','shop')],nav=1)
scr(G,'Shop','Gaâmtachi shop',[BONG_TABS(2),PET('Gaâmtachi, dressed up',120),COIN('{{coins}} coins','rewards'),CHIPS(['Outfits','Rooms','Toys','Voices'],0,draft='shopTab'),SHOPGRID(),
 SHOPCARD(),NOTE('Not enough coins? No rush. See how coins work.'),LINK('How coins work','earnCoins'),S('Only for fun. No limited-time offers. Can\'t pay with money.')],nav=1)
scr(G,'Rewards','Rewards',[BONG_TABS(3),CARD(S('Coin balance'),H('{{coins}} coins'),tone='warn'),CARD(S('Recent'),RECENTCOINS()),
 BAR('Progress to the 50-day gift','s.together / 50','{{together}} of 50'),ROW('Streak freezes','{{freezes}} left this month'),ROW('How coins work',to='earnCoins'),ROW('Milestones',to='journey')],nav=1)
scr(G,'EarnCoins','How coins work',[H('How coins work'),ROW('Main source','Taking your dose'),ROW('Small','Honest skip, check-in, learning card (once a day)'),ROW('Bonus','Health tasks: HIV test, refill, clinic visit'),ROW('Capped monthly','2-1-1 missions'),
 NOTE('Coins never go down. Nothing health-related can be bought.','good'),S('[Amounts to be tuned]')])
scr(G,'Journey','Our journey',[PET('Gaâmtachi growing',120),H('{{together}} days together'),S('This never resets.'),JOURNEYLIST(),S('Freeze days are placeholders, to be tuned.')],nav=1)
scr(G,'Milestone','Milestone gift',[PET('Gaâmtachi with a gift'),H('A gift for you'),P('We\'ve been together {{giftDays}} days.'),CARD(H('Golden collar'),P('A free cosmetic gift + 1 streak freeze'),tone='warn'),BTN('Open the gift',None,True,act='gift'),BTN('Back to Gaâmtachi\'s room','petRoom')],nav=1)
scr(G,'LearnCard','Learning card',[LEARNCARD()],nav=1)
scr(G,'MiniGame','Catch the stars',[H('Catch the stars'),S('Just for fun. No timer, no coins, nothing is saved.'),S('Drag Gaâmtachi left and right to catch the falling stars.'),STARGAME(),BTN('Back to Gaâmtachi\'s room','petRoom')],nav=1)

# ---------- settings
G='settings'
scr(G,'Settings','Settings',[H('Settings'),S('My PrEP'),ROW('My schedule',to='myPrEP'),ROW('My history and settings',to='myData'),ROW('How Gaâmtachi works',to='intro1'),S('Privacy'),ROW('Privacy and reminders',to='privacy'),ROW('Consent history',to='consentHistory'),
 S('Your pet'),ROW('Change animal or name',to='companionSettings'),ROW('How firm should Gaâmtachi be?',to='petTone'),ROW('What Gaâmtachi remembers',to='petMemory'),
 S('AI'),ROW('AI Advisor','Off by default',to='advisorConsent'),ROW('What the Advisor remembers',to='advisorMemory'),ROW('Phone performance',to='performance'),
 S('Account and backup'),ROW('Backup','{{backupStatus}}',to='backup'),ROW('My devices',to='devices'),ROW('Language',to='language'),ROW('Log out',to='logOut'),ROW('Delete my account and data',to='deleteAccount')],nav=3,back=False)
scr(G,'CompanionSettings','Your companion',[H('Your companion'),COMPANIONUI(False)],note='Change the animal or the name')
scr(G,'MyData','My history and settings',[H('My history and settings'),MYDATA()])
scr(G,'Privacy','Privacy and reminders',[FIELD('Reminder wording','Time to feed your pet',draft='reminderText'),BTN('Save wording',None,False,act='saveReminderText'),SW('Hide the app when I leave it',True,key='hideOnLeave'),SW('Home-screen widget',False,'Shows a generic pet, never your mood',key='widget'),SW('Pet sounds and voice',False,'Off by default',key='petSounds'),
 ROW('PIN lock',to='pinSettings'),SW('Encrypted backup',True,key='backupOn'),ROW('Backup',to='backup')])
scr(G,'ConsentHistory','Consent history',[H('What you agreed to'),CONSENTS()])
scr(G,'PetMemory','What Gaâmtachi remembers',[H('What Gaâmtachi remembers'),CARD(P('Gaâmtachi does not keep notes about what you say. What you type to Gaâmtachi is not saved.'),P('Gaâmtachi only knows your days together, your streak and your coins.')),NOTE('Sensitive things are never brought up unless you do.')])
scr(G,'AdvisorMemory','What the Advisor remembers',[H('What the Advisor remembers'),CARD(P('The Advisor keeps nothing between questions. Each question is sent on its own, with a short summary: your regimen and streak.'),ROW('Questions left this month','{{advisorQuestionsLeft}}'),ROW('Answers you found helpful','{{advisorHelped}} of {{advisorRated}}')),NOTE('Never kept: dose log, journal, name, phone number.'),BTN('Turn off the Advisor',act='advOff'),ADVDELETE()])
scr(G,'Performance','Phone performance',[H('Phone performance'),RADIO('Automatic',True,'Full on this phone'),RADIO('Saver',False,'Written phrases, no generation'),RADIO('Minimal',False,'Reminders and logging only'),SW('Download models on Wi-Fi only',True,key='wifiOnly'),NOTE('Safety help works in every mode.','good')])
scr(G,'Devices','My devices',[H('My devices'),CARD(P('This phone'),SW('Sends my reminders',True,key='remindersHere')),S('A new phone can bring your data back with your backup key, from your own cloud storage.')])
scr(G,'Backup','Backup',[H('Backup'),BACKUPUI()])
scr(G,'BackupKey','Your backup key',[H('Your backup key'),BACKUPKEY()])
scr(G,'PetTone','How firm should Gaâmtachi be?',[H('How firm should Gaâmtachi be?'),PETTONE()])
scr(G,'LogOut','Log out',[H('Log out?'),LOGOUT()])
scr(G,'Language','Language',[LANGPICK(),S('Safety help and reminders work in both languages. Some wording is still being reviewed.'),BTN('Done','<back>',True)])
scr(G,'DeleteAccount','Delete my account',[H('Delete my account'),P('This removes your backup from your cloud storage, your Advisor consent and counts, and the records on this phone. Signing out of Google or Apple is not part of it.'),CHECK('Also erase the data on this phone'),CHECK('I understand this is permanent'),BTN('Delete my account','main',True,act='delete'),LINK('Cancel','settings')])

# ------------- emit
import shutil
names=[x['name'] for x in SCREENS]
low=lambda n:n[0].lower()+n[1:]
rn={n:low(n) for n in names}
for sc in SCREENS:
    for b in sc['body']+sc['bottom']:
        for m in re.findall(r'R\.(\w+)',b):
            assert m in rn.values(),(sc['name'],m)
boards=names  # mockup coverage check removed in the shipped copy
print('screens',len(names))
groups={}
for sc in SCREENS: groups.setdefault(sc['group'],[]).append(sc)
shutil.rmtree(OUT+'/screens',ignore_errors=True); os.makedirs(OUT+'/screens')
for g,lst in groups.items():
    out=["// Generated screens (layout + interactions). Interactions call the store, which appends events.","import 'package:flutter/material.dart';","import '../../app/routes.dart';","import '../../l10n/l10n.dart';","import '../kit.dart';",""]
    for sc in lst:
        args=[f"title: {L(sc['title'])}"]
        if not sc['back']: args.append('back: false')
        if sc['nav'] is not None: args.append(f"nav: {sc['nav']}")
        if sc['dark']: args.append('dark: true')
        if sc['help']: args.append('help: true')
        allb=sc['body']+sc['bottom']
        uses=any((": s." in b) or ('s.missionUsed' in b) or ('s.together' in b) for b in allb)
        body=",\n        ".join(sc['body'])
        args.append("children: [\n        "+body+",\n      ]")
        if sc['bottom']: args.append("bottom: [\n        "+",\n        ".join(sc['bottom'])+",\n      ]")
        note=f"/// {sc['title']}"+(f" ({sc['note']})" if sc['note'] else '')
        pre="    final s = StoreScope.of(context);\n" if uses else ''
        out.append(f"{note}\nclass {sc['name']}Screen extends StatelessWidget {{\n  const {sc['name']}Screen({{super.key}});\n\n  @override\n  Widget build(BuildContext context) {{\n{pre}    return WScaffold(\n      "+",\n      ".join(args)+",\n    );\n  }\n}\n")
    open(f"{OUT}/screens/{g}.dart",'w',encoding='utf-8').write("\n".join(out))
r=["// One route name per screen. Generated.","class R {","  R._();","  static const String index = '/';"]
for n in names: r.append(f"  static const String {rn[n]} = '/{rn[n]}';")
r.append("}")
open(f"{ROOT}/app/routes.dart",'w').write("\n".join(r)+"\n")
imps="".join(f"import '../ui/screens/{g}.dart';\n" for g in groups)
m=["import 'package:flutter/material.dart';","import 'package:flutter_localizations/flutter_localizations.dart';","","import '../l10n/l10n.dart';","import '../store/app_store.dart';","import '../store/store_scope.dart';","import '../ui/home_router.dart';","import '../ui/my_prep_router.dart';","import '../ui/kit.dart';","import '../ui/wire_index.dart';","import 'routes.dart';","import 'theme.dart';",imps.rstrip(),"",
"class GaamtachiApp extends StatefulWidget {","  const GaamtachiApp({super.key, this.store, this.initialRoute = R.index});","  final AppStore? store;","  final String initialRoute;","","  @override","  State<GaamtachiApp> createState() => _GaamtachiAppState();","}","",
"class _GaamtachiAppState extends State<GaamtachiApp> with WidgetsBindingObserver {","  late final AppStore _store = widget.store ?? AppStore();","  AppLang _lang = L10n.lang;","  bool _covered = false; // app not in front and the person asked to hide it","  bool _locked = false; // the PIN screen is up","  bool _petOnly = false; // only the pet is showing","  final GlobalKey<NavigatorState> _nav = GlobalKey<NavigatorState>();","","  // Only a language change rebuilds the whole app; everything else listens on its own.","  void _onStore() {","    if (L10n.lang != _lang) setState(() => _lang = L10n.lang);","    if (_store.locked != _locked || _store.petOnly != _petOnly) {","      FocusManager.instance.primaryFocus?.unfocus(); // no keyboard left open under the lock","      setState(() {","        _locked = _store.locked;","        _petOnly = _store.petOnly;","      });","    }","  }","","","  @override","  void initState() {","    super.initState();","    WidgetsBinding.instance.addObserver(this);","    _store.addListener(_onStore);","  }","","  @override","  void didChangeAppLifecycleState(AppLifecycleState state) {","    if (state == AppLifecycleState.resumed) {","      _store.onBackInApp();","      _store.onClockTick();","    } else {","      _store.onLeftApp();","    }","    if (state == AppLifecycleState.paused) {","      _store.flush();","      _store.cancelListening(); // the mic is never open in the background","    }","    final away = state != AppLifecycleState.resumed && _store.hideOnLeave;","    if (away != _covered) setState(() => _covered = away);","  }","","  @override","  void didChangeMetrics() => _store.onClockTick();","","  @override","  void dispose() {","    _store.removeListener(_onStore);","    WidgetsBinding.instance.removeObserver(this);","    if (widget.store == null) _store.dispose();","    super.dispose();","  }","","  @override","  Widget build(BuildContext context) {","    return StoreScope(","      store: _store,","      child: MaterialApp(","        title: 'Gaâmtachi',","        debugShowCheckedModeBanner: false,","        navigatorKey: _nav,","        locale: Locale(_lang.name),","        supportedLocales: const [Locale('en'), Locale('vi')],","        localizationsDelegates: GlobalMaterialLocalizations.delegates,","        builder: (context, child) => WWebFrame(child: Stack(textDirection: TextDirection.ltr, children: [Positioned.fill(child: LangScope(lang: _lang, child: child ?? const SizedBox.shrink())), if (_petOnly && !_locked) Positioned.fill(child: LangScope(lang: _lang, child: const WPetOnlyRoom())), if (_locked) Positioned.fill(child: LangScope(lang: _lang, child: WLockScreen(onErased: () => _nav.currentState?.pushNamedAndRemoveUntil(R.main, (_) => false)))), if (_covered) const Positioned.fill(child: WPrivacyCover())])),","        theme: buildTheme(dark: false),","        initialRoute: widget.initialRoute,","        routes: {","          R.index: (_) => const WireIndexScreen(),","          R.home: (_) => const HomeRouterScreen(),"]
for n in names:
    if n=='Home': continue
    if n=='MyPrEP':
        m.append("          R.myPrEP: (_) => const MyPrEPRouterScreen(),")
        continue
    m.append(f"          R.{rn[n]}: (_) => const {n}Screen(),")
m+=["        },","      ),","    );","  }","}",""]
open(f"{ROOT}/app/app.dart",'w').write("\n".join(m))
# index
ix=["import 'package:flutter/material.dart';","","import '../app/routes.dart';","import 'kit.dart';","","/// Lists every screen so reviewers can jump to any of them.","class WireIndexScreen extends StatelessWidget {","  const WireIndexScreen({super.key});","","  static const List<(String, String, String)> _all = ["]
for g,lst in groups.items():
    for sc in lst: ix.append(f"    ({L(g)}, {L(sc['title'])}, R.{rn[sc['name']]}),")
ix+=["  ];","","  @override","  Widget build(BuildContext context) {","    String? group;","    final tiles = <Widget>[];","    for (final e in _all) {","      if (e.$1 != group) {","        group = e.$1;","        tiles.add(Padding(","          padding: const EdgeInsets.only(top: 12),","          child: WS(e.$1.replaceAll('_', ' ').toUpperCase()),","        ));","      }","      tiles.add(WRow(e.$2, to: e.$3));","    }","    tiles.add(const WGap(12));","    tiles.add(WProto('Start the demo over', to: R.home, act: (c) {","      StoreScope.of(c).resetDemo();","      return null;","    }));","    return WScaffold(title: 'All screens (${_all.length})', back: false, children: tiles);","  }","}",""]
open(f"{OUT}/wire_index.dart",'w').write("\n".join(ix))
