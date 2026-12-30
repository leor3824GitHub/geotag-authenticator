/** Undoes what an interrupted phone run left behind. */
import { Phone } from './phone.ts';

await (await Phone.connect()).restore();
