#import "SGCLAudioConverter.h"
#import <FLAC/stream_decoder.h>
#import <lame/lame.h>
#import <limits.h>
#import <stdio.h>
#import <stdlib.h>

static NSString *const SGCLAudioConverterErrorDomain = @"SGCLAudioConverterErrorDomain";

typedef struct {
    FILE *output;
    lame_t encoder;
    unsigned channels;
    unsigned bitsPerSample;
    BOOL configured;
    BOOL failed;
} SGCLFLACContext;

static void SGCLSetConversionError(NSError **error, NSString *message) {
    if (error) *error = [NSError errorWithDomain:SGCLAudioConverterErrorDomain
                                            code:1
                                        userInfo:@{NSLocalizedDescriptionKey: message ?: @"Audio conversion failed."}];
}

static FLAC__StreamDecoderWriteStatus SGCLFLACWrite(const FLAC__StreamDecoder *decoder,
    const FLAC__Frame *frame, const FLAC__int32 * const samples[], void *clientData) {
    SGCLFLACContext *context = (SGCLFLACContext *)clientData;
    if (!context->configured || context->failed) return FLAC__STREAM_DECODER_WRITE_STATUS_ABORT;
    unsigned count = frame->header.blocksize;
    short *left = (short *)malloc(sizeof(short) * count);
    short *right = (short *)malloc(sizeof(short) * count);
    int mp3Capacity = (int)(1.25 * count + 7200);
    unsigned char *mp3 = (unsigned char *)malloc((size_t)mp3Capacity);
    if (!left || !right || !mp3) {
        free(left); free(right); free(mp3);
        context->failed = YES;
        return FLAC__STREAM_DECODER_WRITE_STATUS_ABORT;
    }

    int shift = (int)context->bitsPerSample - 16;
    for (unsigned i = 0; i < count; i++) {
        int64_t l = samples[0][i];
        int64_t r = context->channels > 1 ? samples[1][i] : l;
        if (shift > 0) { l >>= shift; r >>= shift; }
        else if (shift < 0) { l <<= -shift; r <<= -shift; }
        if (l > SHRT_MAX) l = SHRT_MAX; if (l < SHRT_MIN) l = SHRT_MIN;
        if (r > SHRT_MAX) r = SHRT_MAX; if (r < SHRT_MIN) r = SHRT_MIN;
        left[i] = (short)l;
        right[i] = (short)r;
    }

    int bytes = lame_encode_buffer(context->encoder, left, right, (int)count, mp3, mp3Capacity);
    if (bytes < 0 || (bytes > 0 && fwrite(mp3, 1, (size_t)bytes, context->output) != (size_t)bytes)) {
        context->failed = YES;
    }
    free(left); free(right); free(mp3);
    return context->failed ? FLAC__STREAM_DECODER_WRITE_STATUS_ABORT : FLAC__STREAM_DECODER_WRITE_STATUS_CONTINUE;
}

static void SGCLFLACMetadata(const FLAC__StreamDecoder *decoder,
    const FLAC__StreamMetadata *metadata, void *clientData) {
    SGCLFLACContext *context = (SGCLFLACContext *)clientData;
    if (metadata->type != FLAC__METADATA_TYPE_STREAMINFO || context->configured) return;
    unsigned channels = metadata->data.stream_info.channels;
    unsigned rate = metadata->data.stream_info.sample_rate;
    unsigned bits = metadata->data.stream_info.bits_per_sample;
    if ((channels != 1 && channels != 2) || rate < 8000 || rate > 48000 || bits < 8 || bits > 32) {
        context->failed = YES;
        return;
    }
    context->encoder = lame_init();
    if (!context->encoder ||
        lame_set_in_samplerate(context->encoder, (int)rate) < 0 ||
        lame_set_num_channels(context->encoder, (int)channels) < 0 ||
        lame_set_brate(context->encoder, 192) < 0 ||
        lame_set_quality(context->encoder, 5) < 0 ||
        lame_init_params(context->encoder) < 0) {
        context->failed = YES;
        return;
    }
    context->channels = channels;
    context->bitsPerSample = bits;
    context->configured = YES;
}

static void SGCLFLACError(const FLAC__StreamDecoder *decoder,
    FLAC__StreamDecoderErrorStatus status, void *clientData) {
    ((SGCLFLACContext *)clientData)->failed = YES;
}

BOOL SGCLConvertFLACToMP3(NSURL *sourceURL, NSURL *destinationURL, NSError **error) {
    if (error) *error = nil;
    FILE *output = fopen(destinationURL.fileSystemRepresentation, "wb");
    if (!output) {
        SGCLSetConversionError(error, @"Could not create the converted MP3 file.");
        return NO;
    }

    SGCLFLACContext context = {0};
    context.output = output;
    FLAC__StreamDecoder *decoder = FLAC__stream_decoder_new();
    BOOL ok = decoder != NULL;
    if (ok) {
        FLAC__StreamDecoderInitStatus init = FLAC__stream_decoder_init_file(
            decoder, sourceURL.fileSystemRepresentation, SGCLFLACWrite,
            SGCLFLACMetadata, SGCLFLACError, &context);
        ok = init == FLAC__STREAM_DECODER_INIT_STATUS_OK;
    }
    if (ok) ok = FLAC__stream_decoder_process_until_end_of_stream(decoder);
    if (ok && context.configured && !context.failed) {
        unsigned char flush[7200];
        int bytes = lame_encode_flush(context.encoder, flush, (int)sizeof(flush));
        if (bytes < 0 || (bytes > 0 && fwrite(flush, 1, (size_t)bytes, output) != (size_t)bytes)) ok = NO;
    } else {
        ok = NO;
    }

    if (decoder) {
        FLAC__stream_decoder_finish(decoder);
        FLAC__stream_decoder_delete(decoder);
    }
    if (context.encoder) lame_close(context.encoder);
    if (fclose(output) != 0) ok = NO;

    if (!ok || context.failed) {
        [[NSFileManager defaultManager] removeItemAtURL:destinationURL error:nil];
        SGCLSetConversionError(error, @"This FLAC file could not be decoded or encoded as MP3. The original Drive file was not changed.");
        return NO;
    }
    return YES;
}
