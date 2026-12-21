import {describe,expect,it} from 'vitest';
import {scoreEntryTest} from '../functions/submit-entry-test/scoring';
import bank from '../seed/entry-test-questions.json';
const qs=bank as {id:number;answers:{id:string;text:string;trait:'chaos'|'charm'|'strategy'|'temper'}[]}[];
describe('entry test scoring',()=>{
 it('awards exactly one point per scenario',()=>{const a=qs.map(q=>({questionId:q.id,answerId:q.answers[0].id})).concat([{questionId:9,answerId:'bimpe-fire'}]);const r=scoreEntryTest(a,qs);expect(Object.values(r.scores).reduce((x,y)=>x+y,0)).toBe(8);});
 it('uses latest question to break a tie',()=>{const ids=['1a','2a','3a','4a','5a','6a','7a','8b'];const a=ids.map((answerId,i)=>({questionId:i+1,answerId})).concat([{questionId:9,answerId:'bimpe-fire'}]);expect(scoreEntryTest(a,qs).winner).toBe('charm');});
 it('rejects missing or out-of-order answers',()=>{expect(()=>scoreEntryTest([],qs)).toThrow();expect(()=>scoreEntryTest([{questionId:2,answerId:'1a'}],qs)).toThrow();});
});