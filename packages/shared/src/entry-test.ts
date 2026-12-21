export type TraitGroup='chaos'|'charm'|'strategy'|'temper';
export interface EntryAnswer{questionId:number;answerId:string}
export interface ScenarioQuestion{id:number;prompt:string;answers:{id:string;text:string}[]}
export interface CatchphraseOption{slug:string;name:string;catchphrase:string}
export interface ApplicantCharacterCard{id:string;slug:string;name:string;title:string|null;trait_group:TraitGroup;chaos:number;charm:number;strategy:number;temper:number;crazy_part:string;catchphrase:string;catalog_version:number}
