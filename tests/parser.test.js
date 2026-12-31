// Run from the repo root: node tests/parser.test.js
const fs=require('fs');eval(fs.readFileSync('src/parser.js','utf8')+';globalThis.P=parseReminder;globalThis.C=catchUp;globalThis.N=nextRepeat;globalThis.RT=repeatText;globalThis.T=tonight');
const now=new Date(2026,11,28,14,30).getTime();let bad=0,n=0;
const f=d=>{d=new Date(d);const z=x=>String(x).padStart(2,'0');return z(d.getDate())+' '+z(d.getHours())+':'+z(d.getMinutes())};
function t(s,title,due,at=now){n++;const r=P(s,at);const g=r?r.title+'|'+f(r.due):'null',w=title===null?'null':title+'|'+due;if(g!==w){bad++;console.log('FAIL',s,'got',g,'want',w)}}
t('drink water in 20 min','Drink water','28 14:50');t('call mom at 5pm','Call mom','28 17:00');
t('remind me to call mum at 5:30 pm','Call mum','28 17:30');t('in an hour check oven','Check oven','28 15:30');
t('stretch in 1h 30m','Stretch','28 16:00');t('stretch in 1.5 hours','Stretch','28 16:00');t('tea in half an hour','Tea','28 15:00');
t('tea in an hour and a half','Tea','28 16:00');
t('gym at 7','Gym','28 19:00');t('gym at 9','Gym','28 21:00');t('gym at 2','Gym','29 14:00');t('standup at 9am','Standup','29 09:00');
t('train at 17:45','Train','28 17:45');t('train at 09:15','Train','29 09:15');t('interview tomorrow at 10','Interview','29 10:00');
t('interview tomorrow at 5','Interview','29 17:00');t('pay rent on friday','Pay rent','01 09:00');t('pay rent on friday at 3pm','Pay rent','01 15:00');
t('lunch at noon','Lunch','29 12:00');t('sleep at midnight','Sleep','29 00:00');t('movie tonight','Movie','28 20:00');t('movie tonight at 9','Movie','28 21:00');
t('send CV tomorrow morning','Send CV','29 09:00');t('email Alex in 2 days at 4pm','Email Alex','30 16:00');t('call bank in 1 week','Call bank','04 09:00');
t('buy milk',null);t('read 2 papers',null);t('morning run',null);t('water in 45 seconds','Water','28 14:30');t('buy sat nav at 6pm','Buy sat nav','28 18:00');
t('drink water in twenty minutes','Drink water','28 14:50');t('meet Sam at 5pm at Soho','Meet Sam at Soho','28 17:00');t('call at 25:00',null);t('in 0 min x',null);
t('at 5pm','Reminder','28 17:00');t('post today at 3','Post','28 15:00');t('call mom at 5pm.','Call mom.','28 17:00');

// new: x(text, wanted fields)
function x(s,w,at=now){n++;const r=P(s,at)||{};const g={title:r.title,due:r.due&&f(r.due),rep:r.repeats&&RT(r.repeats),link:r.link,focus:r.focus,vague:r.vague,problem:r.problem&&true};
 for(const k of new Set([...Object.keys(g),...Object.keys(w)]))if(g[k]!==w[k]){bad++;console.log('FAIL',s,k,'got',g[k],'want',w[k]);}}
x('send 3 applications every weekday at 10am',{title:'Send 3 applications',due:'29 10:00',rep:'Every weekday at 10:00'});
x('check LinkedIn messages every day at 6pm',{title:'Check LinkedIn messages',due:'28 18:00',rep:'Every day at 18:00'});
x('at 9:30 every monday and thursday review pipeline',{title:'Review pipeline',due:'31 09:30',rep:'Every Mon, Thu at 09:30'});
x('review every mon, wed and fri at 8',{title:'Review',due:'30 08:00',rep:'Every Mon, Wed, Fri at 08:00'});
x('drink water every hour',{title:'Drink water',due:'28 15:30',rep:'Every hour'});x('drink water every 90 minutes',{title:'Drink water',due:'28 16:00',rep:'Every 90 min'});
x('plan the day every morning',{title:'Plan the day',due:'29 09:00',rep:'Every day at 09:00'});x('journal every night at 10',{title:'Journal',due:'28 22:00',rep:'Every day at 22:00'});
x('call home every sunday at 5',{title:'Call home',due:'03 17:00',rep:'Every Sun at 17:00'});x('gym every weekend',{title:'Gym',due:'02 09:00',rep:'Every weekend at 09:00'});
x('stand up daily at 9am',{title:'Stand up',due:'29 09:00',rep:'Every day at 09:00'});
x('pay rent every month',{problem:true});x('review every 2 weeks on friday',{problem:true});x('ping every 2 minutes',{problem:true});
x('apply https://www.linkedin.com/jobs/view/4123456789/?at=5pm&x=10:30 at 4pm',{title:'Apply',due:'28 16:00',link:'https://www.linkedin.com/jobs/view/4123456789/?at=5pm&x=10:30'});
x('https://jobs.lever.co/acme/abc tomorrow at 10',{title:'Open jobs.lever.co',due:'29 10:00',link:'https://jobs.lever.co/acme/abc'});
x('look at linkedin.com/jobs/view/12 in 20 min',{title:'Look at',due:'28 14:50',link:'https://linkedin.com/jobs/view/12'});
x('email a.b@acme.com at 5pm',{title:'Email a.b@acme.com',due:'28 17:00'});
x('https://x.com/a',{});
x('applied to Acme',{title:'Follow up with Acme',due:'04 10:00'});   // 2 Jan is a Saturday
x('I just applied to Acme for Consultant today',{title:'Follow up with Acme (Consultant)',due:'04 10:00'});
x('applied for the Consultant role at Acme in 3 days',{title:'Follow up with Acme (Consultant role)',due:'31 09:00'});
x('applied to Birchwood in 5 days at 10am https://birchwood.com/jobs/1',{title:'Follow up with Birchwood',due:'02 10:00',link:'https://birchwood.com/jobs/1'});
x('follow up with Acme in 5 days at 10am',{title:'Follow up with Acme',due:'02 10:00'});
x('focus 45 min on Acme application',{title:'Acme application',focus:45});x('focus on Acme application',{title:'Acme application',focus:45});
x('focus 25',{title:'',focus:25});x('focus for 1 hour',{title:'',focus:60});x('focus on CV for 30 min',{title:'CV',focus:30});x('focus 900',{problem:true});
x('focus group at 5pm',{title:'Focus group',due:'28 17:00'});x('focus on pitch at 5pm',{title:'Focus on pitch',due:'28 17:00'});
x('networking at 4pm',{title:'Networking',due:'28 16:00',vague:true});x('message two Northgate contacts at 4pm',{title:'Message two Northgate contacts',due:'28 16:00'});
const D=(d,h,m=0)=>new Date(2026,11,d,h,m).getTime(),W='days:1,2,3,4,5@10:00';
const e=(a,b,s)=>{n++;if(a!==b){bad++;console.log('FAIL',s,f(a),f(b))}};
e(N(W,D(31,10)),new Date(2027,0,1,10).getTime(),'after thu');e(N(W,new Date(2027,0,1,10).getTime()),new Date(2027,0,4,10).getTime(),'fri to mon');
e(C(W,D(28,10),D(28,14)),D(28,10),'same day stays');e(C(W,D(28,10),D(30,9)),D(30,10),'old ones skipped, today still to come');
e(C(W,D(28,10),D(30,11)),D(30,10),'today overdue');e(C('days:1@10:00',D(28,10),D(30,9)),D(28,10),'weekly miss still brought');e(C('each:60',D(28,10),D(30,9)),D(28,10),'hourly');
console.log(n-bad+'/'+n,f(T(now)),T(new Date(2026,11,28,22).getTime()));

process.exit(bad?1:0);
