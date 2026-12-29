import { Global, Module } from '@nestjs/common';

import { ErrorLog } from './error-log.js';

@Global()
@Module({ providers: [ErrorLog], exports: [ErrorLog] })
export class ErrorLogModule {}
