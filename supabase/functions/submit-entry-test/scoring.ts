type TraitGroup='chaos'|'charm'|'strategy'|'temper';
type Answer={questionId:number;answerId:string};
type Question={id:number;answers:{id:string;text:string;trait:TraitGroup}[]};
type Scores=Record<TraitGroup,number>;
const traits:TraitGroup[]=['chaos','charm','strategy','temper'];
export function scoreScenarioAnswers(answers:Answer[],bank:Question[]){
 if(!Array.isArray(answers)||answers.length!==8||bank.length!==8)throw new Error('Answer all eight scenario questions.');
 const scores:Scores={chaos:0,charm:0,strategy:0,temper:0};const selected:TraitGroup[]=[];
 for(let i=0;i<8;i++){
  const a=answers[i],q=bank[i];
  if(!a||a.questionId!==q.id||typeof a.answerId!=='string')throw new Error('Answers are incomplete or out of order.');
  const option=q.answers.find(x=>x.id===a.answerId);
  if(!option||!traits.includes(option.trait))throw new Error('An answer is invalid.');
  scores[option.trait]++;selected.push(option.trait);
 }
 const high=Math.max(...traits.map(t=>scores[t]));const tied=traits.filter(t=>scores[t]===high);
 const winner=[...selected].reverse().find(t=>tied.includes(t))!;
 return {scores,winner};
}
export function scoreEntryTest(answers:Answer[],bank:Question[]){
 if(!Array.isArray(answers)||answers.length!==9)throw new Error('Answer all nine questions.');
 if(!answers[8]||answers[8].questionId!==9||typeof answers[8].answerId!=='string')throw new Error('Choose a character catchphrase.');
 return scoreScenarioAnswers(answers.slice(0,8),bank);
}