export type TraitGroup='chaos'|'charm'|'strategy'|'temper';
export type TraitScores=Record<TraitGroup,number>;
export interface EntryAnswer{questionId:number;answerId:string}
export interface ScenarioQuestion{id:number;prompt:string;answers:{id:string;text:string;trait:TraitGroup}[]}
export interface ApplicantCharacterCard{id:string;slug:string;name:string;title:string|null;trait_group:TraitGroup;chaos:number;charm:number;strategy:number;temper:number;crazy_part:string;catchphrase:string;catalog_version:number}
export const CHARACTER_GROUPS:Record<TraitGroup,{slug:string;name:string;catchphrase:string}[]>={
chaos:[{slug:'bimpe-fire',name:'Bimpe',catchphrase:'I have receipts.'},{slug:'emeka-the-prophet',name:'Emeka',catchphrase:'I saw it in a dream.'},{slug:'chidera-omo-lagos',name:'Chidera',catchphrase:'Na Lagos born me.'},{slug:'baba-ibeji',name:'Baba Ibeji',catchphrase:'A proverb has two sides.'}],
charm:[{slug:'wale-showmance-king',name:'Wale',catchphrase:'Love is a strategy.'},{slug:'slim-tall-tayo',name:'Slim Tall Tayo',catchphrase:'Who, me? I dey sleep.'},{slug:'hauwa-the-diva',name:'Hauwa',catchphrase:'Fix the lighting first.'},{slug:'iyabo-untouchable',name:'Iyabo',catchphrase:'Madam President is speaking.'}],
strategy:[{slug:'sade-the-banker',name:'Sade',catchphrase:'Interest dey run.'},{slug:'mimi-gold',name:'Mimi Gold',catchphrase:'Strategy, darling.'},{slug:'aunty-nkechi',name:'Aunty Nkechi',catchphrase:'Rice for favour.'},{slug:'pastor-tobi',name:'Pastor Tobi',catchphrase:'God dey see una.'}],
temper:[{slug:'ngozi-dont-test-me',name:'Ngozi',catchphrase:"Don't test me o."},{slug:'tunde-area-boy',name:'Tunde',catchphrase:'Area na my area.'},{slug:'coach-dayo',name:'Coach Dayo',catchphrase:'5am, no excuses.'}]};
