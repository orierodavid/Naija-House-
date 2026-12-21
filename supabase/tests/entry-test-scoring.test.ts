import {describe,expect,it} from 'vitest';
import {scoreEntryTest} from '../functions/submit-entry-test/scoring';
import privateBank from '../functions/_shared/entry-test-questions.json';
import publicBank from '../seed/entry-test-questions.json';
const qs=privateBank as {id:number;answers:{id:string;text:string;trait:'chaos'|'charm'|'strategy'|'temper'}[]}[];
const submit=(ids:string[])=>ids.map((answerId,i)=>({questionId:i+1,answerId})).concat([{questionId:9,answerId:'bimpe-fire'}]);
describe('entry test scoring',()=>{
 it('awards exactly one point per scenario',()=>{const r=scoreEntryTest(submit(qs.map(q=>q.answers[0].id)),qs);expect(Object.values(r.scores).reduce((x,y)=>x+y,0)).toBe(8);});
 it('gives every trait exactly one option in every scenario',()=>{for(const q of qs){expect(q.answers.map(a=>a.trait).sort()).toEqual(['chaos','charm','strategy','temper']);}});
 it('uses the latest question among tied top traits',()=>{expect(scoreEntryTest(submit(['1a','2a','3a','4a','5a','6a','7a','8b']),qs).winner).toBe('charm');});
 it('ignores later answers outside the tied leaders',()=>{expect(scoreEntryTest(submit(['1a','2a','3d','4a','5c','6d','7d','8d']),qs).winner).toBe('charm');});
 it('does not ship scoring metadata in the applicant question bank',()=>{for(const q of publicBank as {answers:{id:string;text:string;trait?:string}[]}[]){for(const a of q.answers)expect(a).not.toHaveProperty('trait');}});
 it('rejects missing or out-of-order answers',()=>{expect(()=>scoreEntryTest([],qs)).toThrow();expect(()=>scoreEntryTest([{questionId:2,answerId:'1a'}],qs)).toThrow();});
});